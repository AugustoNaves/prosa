//! The two tracks on disk: 16 kHz, mono, 16-bit WAV, on the same clock (TrackWriter.swift).
//! Each block of audio carries the moment its first sample was captured. When a track falls more
//! than 100 ms behind that moment (the system audio sends nothing while nothing plays) the gap is
//! filled with silence; when it runs more than 250 ms ahead, the extra is cut.

use std::fs::File;
use std::io::{BufWriter, Read, Seek, SeekFrom, Write};
use std::path::Path;
use std::time::Instant;

pub const RATE: u32 = 16_000;
const MAX_BEHIND: i64 = (RATE / 10) as i64; // 100 ms
const MAX_AHEAD: i64 = (RATE / 4) as i64; // 250 ms

/// Streaming resampler to 16 kHz: a low-pass windowed-sinc filter, then linear interpolation.
pub struct Resampler {
    input_rate: u32,
    step: f64,
    pos: f64,
    taps: Vec<f32>,
    fir_history: Vec<f32>,
    filtered: Vec<f32>,
}

impl Resampler {
    pub fn new(input_rate: u32) -> Resampler {
        let taps = if input_rate > RATE { low_pass(input_rate) } else { vec![1.0] };
        Resampler {
            input_rate,
            step: input_rate as f64 / RATE as f64,
            pos: 0.0,
            fir_history: vec![0.0; taps.len() - 1],
            taps,
            filtered: Vec::new(),
        }
    }

    pub fn input_rate(&self) -> u32 {
        self.input_rate
    }

    pub fn process(&mut self, input: &[f32]) -> Vec<f32> {
        if self.input_rate == RATE {
            return input.to_vec();
        }
        let n = self.taps.len();
        let mut extended = std::mem::take(&mut self.fir_history);
        extended.extend_from_slice(input);
        for i in 0..input.len() {
            let window = &extended[i..i + n];
            self.filtered.push(window.iter().zip(&self.taps).map(|(x, t)| x * t).sum());
        }
        self.fir_history = extended[extended.len() - (n - 1)..].to_vec();

        let mut out = Vec::with_capacity((input.len() as f64 / self.step) as usize + 2);
        while self.pos + 1.0 < self.filtered.len() as f64 {
            let i = self.pos.floor() as usize;
            let frac = (self.pos - i as f64) as f32;
            out.push(self.filtered[i] * (1.0 - frac) + self.filtered[i + 1] * frac);
            self.pos += self.step;
        }
        let consumed = (self.pos.floor() as usize).min(self.filtered.len());
        self.filtered.drain(..consumed);
        self.pos -= consumed as f64;
        out
    }
}

/// 63-tap low-pass at 7.2 kHz (below the 8 kHz Nyquist of the output), Blackman window.
fn low_pass(input_rate: u32) -> Vec<f32> {
    let n = 63usize;
    let m = (n - 1) as f64 / 2.0;
    let fc = 7_200.0 / input_rate as f64;
    let mut taps: Vec<f64> = (0..n)
        .map(|i| {
            let x = i as f64 - m;
            let sinc = if x == 0.0 {
                2.0 * fc
            } else {
                (2.0 * std::f64::consts::PI * fc * x).sin() / (std::f64::consts::PI * x)
            };
            let w = 0.42 - 0.5 * (2.0 * std::f64::consts::PI * i as f64 / (n - 1) as f64).cos()
                + 0.08 * (4.0 * std::f64::consts::PI * i as f64 / (n - 1) as f64).cos();
            sinc * w
        })
        .collect();
    let sum: f64 = taps.iter().sum();
    taps.iter_mut().for_each(|t| *t /= sum);
    taps.into_iter().map(|t| t as f32).collect()
}

#[derive(Debug, Clone, Default)]
pub struct TrackStats {
    pub samples: u64,
    pub peak: f32,
    pub silence_added: u64,
    pub cut: u64,
    pub blocks: u64,
}

impl TrackStats {
    pub fn seconds(&self) -> f64 {
        self.samples as f64 / RATE as f64
    }
}

pub struct TrackWriter {
    writer: hound::WavWriter<BufWriter<File>>,
    resampler: Option<Resampler>,
    pub stats: TrackStats,
    last_flush: Instant,
}

impl TrackWriter {
    pub fn create(path: &Path) -> Result<TrackWriter, String> {
        let spec = hound::WavSpec {
            channels: 1,
            sample_rate: RATE,
            bits_per_sample: 16,
            sample_format: hound::SampleFormat::Int,
        };
        let writer = hound::WavWriter::create(path, spec).map_err(|e| format!("could not create {}: {e}", path.display()))?;
        Ok(TrackWriter {
            writer,
            resampler: None,
            stats: TrackStats::default(),
            last_flush: Instant::now(),
        })
    }

    /// One block of mono audio at `rate`, whose first sample was captured `time` seconds after
    /// the recording's common starting point.
    pub fn push(&mut self, time: f64, rate: u32, mono: &[f32]) {
        if self.resampler.as_ref().map(|r| r.input_rate()) != Some(rate) {
            self.resampler = Some(Resampler::new(rate));
        }
        let out = self.resampler.as_mut().map(|r| r.process(mono)).unwrap_or_default();
        self.stats.blocks += 1;
        let expected = (time * RATE as f64).round() as i64;
        let drift = expected - self.stats.samples as i64;
        let mut start = 0usize;
        if drift > MAX_BEHIND {
            self.write_silence(drift as u64);
            self.stats.silence_added += drift as u64;
        } else if drift < -MAX_AHEAD {
            start = ((-drift) as usize).min(out.len());
            self.stats.cut += start as u64;
        }
        for &s in &out[start..] {
            self.stats.peak = self.stats.peak.max(s.abs());
            let _ = self.writer.write_sample((s.clamp(-1.0, 1.0) * 32767.0) as i16);
        }
        self.stats.samples += (out.len() - start) as u64;
        // Updating the header every few seconds keeps the file readable if Prosa is killed.
        if self.last_flush.elapsed().as_secs() >= 5 {
            let _ = self.writer.flush();
            self.last_flush = Instant::now();
        }
    }

    fn write_silence(&mut self, samples: u64) {
        for _ in 0..samples {
            let _ = self.writer.write_sample(0i16);
        }
        self.stats.samples += samples;
    }

    /// Pads with silence up to `samples`, so both tracks end together.
    pub fn pad_to(&mut self, samples: u64) {
        if samples > self.stats.samples {
            let missing = samples - self.stats.samples;
            self.write_silence(missing);
        }
    }

    pub fn finish(self) -> Result<TrackStats, String> {
        let stats = self.stats.clone();
        self.writer.finalize().map_err(|e| e.to_string())?;
        Ok(stats)
    }
}

/// Fixes the sizes in the header of a WAV file left behind by a crash.
pub fn repair(path: &Path) -> std::io::Result<()> {
    let mut file = std::fs::OpenOptions::new().read(true).write(true).open(path)?;
    let len = file.metadata()?.len();
    let mut head = vec![0u8; 256.min(len as usize)];
    file.read_exact(&mut head)?;
    if len < 44 || &head[0..4] != b"RIFF" {
        return Ok(());
    }
    let Some(data) = head.windows(4).position(|w| w == b"data") else {
        return Ok(());
    };
    let riff_size = (len - 8).min(u32::MAX as u64) as u32;
    let data_size = (len - data as u64 - 8).min(u32::MAX as u64) as u32;
    file.seek(SeekFrom::Start(4))?;
    file.write_all(&riff_size.to_le_bytes())?;
    file.seek(SeekFrom::Start(data as u64 + 4))?;
    file.write_all(&data_size.to_le_bytes())?;
    Ok(())
}

/// Duration (s) and peak (0–1) of a 16-bit WAV.
pub fn measure(path: &Path) -> Result<(f64, f32), String> {
    let mut reader = hound::WavReader::open(path).map_err(|e| e.to_string())?;
    let rate = reader.spec().sample_rate.max(1) as f64;
    let mut peak = 0i32;
    let mut count = 0u64;
    for s in reader.samples::<i16>() {
        let Ok(s) = s else { break };
        peak = peak.max((s as i32).abs());
        count += 1;
    }
    Ok((count as f64 / rate, peak as f32 / 32768.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resamples_48k_to_16k() {
        let mut r = Resampler::new(48_000);
        let tone: Vec<f32> = (0..48_000)
            .map(|i| (i as f32 * 440.0 * 2.0 * std::f32::consts::PI / 48_000.0).sin() * 0.5)
            .collect();
        let mut out = Vec::new();
        for chunk in tone.chunks(480) {
            out.extend(r.process(chunk));
        }
        assert!((out.len() as i64 - 16_000).abs() < 5, "{}", out.len());
        let peak = out[1000..].iter().fold(0f32, |m, s| m.max(s.abs()));
        assert!((peak - 0.5).abs() < 0.02, "{peak}");
    }

    #[test]
    fn fills_gaps_and_repairs() {
        let dir = std::env::temp_dir().join(format!("prosa-wav-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("t.wav");
        let mut w = TrackWriter::create(&path).unwrap();
        w.push(0.0, 16_000, &vec![0.1; 1600]);
        // Nothing for 2 s, then a block: 2 s of silence are added.
        w.push(2.1, 16_000, &vec![0.1; 1600]);
        assert_eq!(w.stats.silence_added, 2.0 as u64 * 16_000);
        w.pad_to(16_000 * 3);
        let stats = w.finish().unwrap();
        assert_eq!(stats.samples, 48_000);
        let (secs, peak) = measure(&path).unwrap();
        assert!((secs - 3.0).abs() < 0.001);
        assert!(peak > 0.09);
        repair(&path).unwrap();
        assert!((measure(&path).unwrap().0 - 3.0).abs() < 0.001);
        let _ = std::fs::remove_dir_all(dir);
    }
}
