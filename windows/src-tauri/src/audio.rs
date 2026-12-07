//! Records the microphone and the system audio (WASAPI loopback of the default output) into two
//! tracks on the same clock (sections 4.1 and 4.2 of the specification).
//!
//! cpal gives every block the QueryPerformanceCounter time of its first frame (from WASAPI's
//! GetBuffer), for both streams, so the tracks line up. A watchdog follows changes of the default
//! devices and reopens a stream that failed (a headset unplugged, for example).

use crate::wav::{TrackStats, TrackWriter};
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::{SampleFormat, StreamInstant};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

pub const MIC_FILE: &str = "mic.wav";
pub const SYSTEM_FILE: &str = "system.wav";

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Track {
    Mic,
    System,
}

struct Block {
    track: Track,
    time: f64,
    rate: u32,
    samples: Vec<f32>,
}

#[derive(Debug, Default, Clone)]
pub struct Summary {
    pub mic: TrackStats,
    pub system: TrackStats,
    pub mic_device: String,
    pub system_device: String,
    pub reopened: u32,
    pub warnings: Vec<String>,
}

pub struct Recording {
    stop: mpsc::Sender<()>,
    thread: Option<JoinHandle<Result<Summary, String>>>,
}

impl Recording {
    /// Starts both streams. Fails only if neither can be opened.
    pub fn start(dir: &Path) -> Result<Recording, String> {
        let mic = TrackWriter::create(&dir.join(MIC_FILE))?;
        let system = TrackWriter::create(&dir.join(SYSTEM_FILE))?;
        let (stop_tx, stop_rx) = mpsc::channel();
        let (ready_tx, ready_rx) = mpsc::channel();
        let dir = dir.to_path_buf();
        let thread = std::thread::Builder::new()
            .name("recorder".into())
            .spawn(move || record(dir, mic, system, stop_rx, ready_tx))
            .map_err(|e| e.to_string())?;
        match ready_rx.recv_timeout(Duration::from_secs(15)) {
            Ok(Ok(())) => Ok(Recording {
                stop: stop_tx,
                thread: Some(thread),
            }),
            Ok(Err(e)) => {
                let _ = thread.join();
                Err(e)
            }
            Err(_) => Err("the audio devices did not answer in 15 s".into()),
        }
    }

    pub fn stop(mut self) -> Result<Summary, String> {
        let _ = self.stop.send(());
        match self.thread.take().map(|t| t.join()) {
            Some(Ok(result)) => result,
            _ => Err("the recording thread stopped unexpectedly".into()),
        }
    }
}

struct Live {
    stream: Option<cpal::Stream>,
    device: String,
    failed: Arc<AtomicBool>,
}

fn record(
    _dir: PathBuf,
    mut mic_writer: TrackWriter,
    mut system_writer: TrackWriter,
    stop: mpsc::Receiver<()>,
    ready: mpsc::Sender<Result<(), String>>,
) -> Result<Summary, String> {
    let host = cpal::default_host();
    let origin: Arc<Mutex<Option<StreamInstant>>> = Arc::new(Mutex::new(None));
    let (tx, rx) = mpsc::channel::<Block>();

    let writer = std::thread::Builder::new()
        .name("track-writer".into())
        .spawn(move || {
            for block in rx {
                match block.track {
                    Track::Mic => mic_writer.push(block.time, block.rate, &block.samples),
                    Track::System => system_writer.push(block.time, block.rate, &block.samples),
                }
            }
            // Both tracks end together.
            let end = mic_writer.stats.samples.max(system_writer.stats.samples);
            mic_writer.pad_to(end);
            system_writer.pad_to(end);
            (mic_writer.finish(), system_writer.finish())
        })
        .map_err(|e| e.to_string())?;

    let mut summary = Summary::default();
    let mut mic = open(&host, Track::Mic, &tx, &origin);
    let mut system = open(&host, Track::System, &tx, &origin);
    if mic.stream.is_none() && system.stream.is_none() {
        let _ = ready.send(Err("no microphone and no audio output could be opened".into()));
        drop(tx);
        let _ = writer.join();
        return Err("no audio device".into());
    }
    if mic.stream.is_none() {
        summary
            .warnings
            .push("The microphone could not be opened: only the system audio was recorded.".into());
    }
    if system.stream.is_none() {
        summary
            .warnings
            .push("The system audio could not be recorded: only the microphone was recorded.".into());
    }
    summary.mic_device = mic.device.clone();
    summary.system_device = system.device.clone();
    let _ = ready.send(Ok(()));

    loop {
        match stop.recv_timeout(Duration::from_secs(2)) {
            Ok(()) | Err(RecvTimeoutError::Disconnected) => break,
            Err(RecvTimeoutError::Timeout) => {}
        }
        for (live, track) in [(&mut mic, Track::Mic), (&mut system, Track::System)] {
            let current = default_device(&host, track).and_then(|d| d.name().ok()).unwrap_or_default();
            let changed = !current.is_empty() && current != live.device;
            if changed || live.failed.load(Ordering::Relaxed) {
                crate::log::info(format!(
                    "{track:?}: {} → reopening on \"{current}\".",
                    if changed { "default device changed" } else { "stream stopped" }
                ));
                live.stream = None;
                *live = open(&host, track, &tx, &origin);
                summary.reopened += 1;
            }
        }
    }
    drop(mic);
    drop(system);
    drop(tx);
    let (mic_stats, system_stats) = writer.join().map_err(|_| "the track writer crashed".to_string())?;
    summary.mic = mic_stats?;
    summary.system = system_stats?;
    Ok(summary)
}

fn default_device(host: &cpal::Host, track: Track) -> Option<cpal::Device> {
    match track {
        Track::Mic => host.default_input_device(),
        Track::System => host.default_output_device(),
    }
}

fn open(host: &cpal::Host, track: Track, tx: &mpsc::Sender<Block>, origin: &Arc<Mutex<Option<StreamInstant>>>) -> Live {
    let failed = Arc::new(AtomicBool::new(false));
    let Some(device) = default_device(host, track) else {
        crate::log::error(format!("{track:?}: no default device."));
        return Live {
            stream: None,
            device: String::new(),
            failed,
        };
    };
    let name = device.name().unwrap_or_else(|_| "?".into());
    match build(&device, track, tx.clone(), origin.clone(), failed.clone()) {
        Ok((stream, description)) => {
            crate::log::info(format!("{track:?}: recording from \"{name}\" ({description})."));
            Live {
                stream: Some(stream),
                device: name,
                failed,
            }
        }
        Err(e) => {
            crate::log::error(format!("{track:?}: could not open \"{name}\": {e}"));
            Live {
                stream: None,
                device: name,
                failed,
            }
        }
    }
}

fn build(
    device: &cpal::Device,
    track: Track,
    tx: mpsc::Sender<Block>,
    origin: Arc<Mutex<Option<StreamInstant>>>,
    failed: Arc<AtomicBool>,
) -> Result<(cpal::Stream, String), String> {
    // For an output device, building an input stream records what it plays (WASAPI loopback).
    let supported = match track {
        Track::Mic => device.default_input_config(),
        Track::System => device.default_output_config(),
    }
    .map_err(|e| e.to_string())?;
    let format = supported.sample_format();
    let config: cpal::StreamConfig = supported.config();
    let channels = config.channels.max(1) as usize;
    let rate = config.sample_rate.0;
    let description = format!("{rate} Hz, {channels} ch, {format:?}");
    let failed_cb = failed.clone();
    let stream = device
        .build_input_stream_raw(
            &config,
            format,
            move |data: &cpal::Data, info: &cpal::InputCallbackInfo| {
                let capture = info.timestamp().capture;
                let time = {
                    let mut o = origin.lock().unwrap_or_else(|e| e.into_inner());
                    let start = *o.get_or_insert(capture);
                    capture.duration_since(&start).map(|d| d.as_secs_f64()).unwrap_or(0.0)
                };
                let samples = to_mono(data, channels);
                if !samples.is_empty() {
                    let _ = tx.send(Block {
                        track,
                        time,
                        rate,
                        samples,
                    });
                }
            },
            move |err| {
                crate::log::error(format!("{track:?}: stream error: {err}"));
                failed_cb.store(true, Ordering::Relaxed);
            },
            None,
        )
        .map_err(|e| e.to_string())?;
    stream.play().map_err(|e| e.to_string())?;
    Ok((stream, description))
}

pub(crate) fn to_mono(data: &cpal::Data, channels: usize) -> Vec<f32> {
    fn mix<T: Copy>(samples: &[T], channels: usize, f: impl Fn(T) -> f32) -> Vec<f32> {
        samples
            .chunks(channels)
            .map(|frame| frame.iter().map(|&s| f(s)).sum::<f32>() / channels as f32)
            .collect()
    }
    match data.sample_format() {
        SampleFormat::F32 => data.as_slice::<f32>().map(|s| mix(s, channels, |x| x)).unwrap_or_default(),
        SampleFormat::I16 => data
            .as_slice::<i16>()
            .map(|s| mix(s, channels, |x| x as f32 / 32768.0))
            .unwrap_or_default(),
        SampleFormat::I32 => data
            .as_slice::<i32>()
            .map(|s| mix(s, channels, |x| x as f32 / 2_147_483_648.0))
            .unwrap_or_default(),
        SampleFormat::U16 => data
            .as_slice::<u16>()
            .map(|s| mix(s, channels, |x| (x as f32 - 32768.0) / 32768.0))
            .unwrap_or_default(),
        SampleFormat::U8 => data
            .as_slice::<u8>()
            .map(|s| mix(s, channels, |x| (x as f32 - 128.0) / 128.0))
            .unwrap_or_default(),
        SampleFormat::F64 => data
            .as_slice::<f64>()
            .map(|s| mix(s, channels, |x| x as f32))
            .unwrap_or_default(),
        _ => Vec::new(),
    }
}
