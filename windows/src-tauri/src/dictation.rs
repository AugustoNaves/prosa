//! Dictation (Dictation.swift): a global shortcut records the microphone; when it stops, the
//! speech is transcribed on this PC, names are fixed with the glossary, the AI may clean the text
//! up, and it is pasted into the app in front (clipboard + Ctrl+V, then the clipboard is given back).
//!
//! - Tap the shortcut: it keeps listening until the next tap. Hold it: it stops on release.
//!   A release before 0.6 s is a tap, and before 1.5 s while the microphone has sent no sound yet.
//! - At most 10 minutes.
//! - The AI clean-up is dropped if the person types or clicks while it runs.
//! - A small window at the bottom of the screen shows it is listening; it never takes the focus.
//!
//! The text is not typed while you speak (the Mac's "Type as You Speak"): whisper on the CPU
//! transcribes in 30-second windows, and on a 4-core CI runner one window took about 8 s to encode
//! (text ready 9.5 s after a 10 s dictation, 33 s after 60 s), so live text would lag far behind.

use crate::wav::TrackWriter;
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use prosa_core::dictation::{self as rules, Shortcut};
use serde_json::json;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager};

// MARK: - Microphone

/// Seconds since the first block, sample rate, mono samples.
type Block = (f64, u32, Vec<f32>);

/// The microphone, recorded to a 16 kHz WAV on its own thread.
struct MicCapture {
    stop: mpsc::Sender<()>,
    thread: Option<JoinHandle<Result<f64, String>>>,
    sent_sound: Arc<AtomicBool>,
    path: PathBuf,
}

impl MicCapture {
    fn start(path: PathBuf) -> Result<MicCapture, String> {
        let mut writer = TrackWriter::create(&path)?;
        let sent_sound = Arc::new(AtomicBool::new(false));
        let (stop_tx, stop_rx) = mpsc::channel::<()>();
        let (ready_tx, ready_rx) = mpsc::channel::<Result<String, String>>();
        let sound = sent_sound.clone();
        let thread = std::thread::Builder::new()
            .name("dictation-mic".into())
            .spawn(move || -> Result<f64, String> {
                let host = cpal::default_host();
                let Some(device) = host.default_input_device() else {
                    let _ = ready_tx.send(Err("no microphone".into()));
                    return Err("no microphone".into());
                };
                let name = device.name().unwrap_or_default();
                let opened = (|| -> Result<(cpal::Stream, mpsc::Receiver<Block>), String> {
                    let supported = device.default_input_config().map_err(|e| e.to_string())?;
                    let format = supported.sample_format();
                    let config: cpal::StreamConfig = supported.config();
                    let channels = config.channels.max(1) as usize;
                    let rate = config.sample_rate.0;
                    let (tx, rx) = mpsc::channel();
                    let origin: Arc<Mutex<Option<cpal::StreamInstant>>> = Arc::new(Mutex::new(None));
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
                                let samples = crate::audio::to_mono(data, channels);
                                if samples.iter().any(|s| s.abs() > 0.0001) {
                                    sound.store(true, Ordering::Relaxed);
                                }
                                let _ = tx.send((time, rate, samples));
                            },
                            |err| crate::log::error(format!("Dictation: microphone error: {err}")),
                            None,
                        )
                        .map_err(|e| e.to_string())?;
                    stream.play().map_err(|e| e.to_string())?;
                    Ok((stream, rx))
                })();
                let (stream, rx) = match opened {
                    Ok(o) => o,
                    Err(e) => {
                        let _ = ready_tx.send(Err(e.clone()));
                        return Err(e);
                    }
                };
                let _ = ready_tx.send(Ok(name));
                loop {
                    match rx.recv_timeout(Duration::from_millis(50)) {
                        Ok((time, rate, samples)) => writer.push(time, rate, &samples),
                        Err(mpsc::RecvTimeoutError::Timeout) => {}
                        Err(mpsc::RecvTimeoutError::Disconnected) => break,
                    }
                    if stop_rx.try_recv().is_ok() {
                        break;
                    }
                }
                drop(stream);
                while let Ok((time, rate, samples)) = rx.try_recv() {
                    writer.push(time, rate, &samples);
                }
                let stats = writer.finish()?;
                Ok(stats.seconds())
            })
            .map_err(|e| e.to_string())?;
        match ready_rx.recv_timeout(Duration::from_secs(10)) {
            Ok(Ok(name)) => {
                crate::log::info(format!("Dictation: listening on \"{name}\"."));
                Ok(MicCapture {
                    stop: stop_tx,
                    thread: Some(thread),
                    sent_sound,
                    path,
                })
            }
            Ok(Err(e)) => Err(e),
            Err(_) => Err("the microphone did not answer in 10 s".into()),
        }
    }

    fn sent_sound(&self) -> bool {
        self.sent_sound.load(Ordering::Relaxed)
    }

    /// Stops and returns the seconds recorded.
    fn stop(mut self) -> Result<f64, String> {
        let _ = self.stop.send(());
        match self.thread.take().map(|t| t.join()) {
            Some(Ok(result)) => result,
            _ => Err("the microphone thread stopped unexpectedly".into()),
        }
    }
}

// MARK: - The small window at the bottom of the screen

pub const HUD: &str = "hud";

/// Creates the indicator (hidden). It is a tool window that never takes the focus.
pub fn create_hud(app: &AppHandle) {
    let built = tauri::WebviewWindowBuilder::new(app, HUD, tauri::WebviewUrl::App("hud.html".into()))
        .title("Prosa")
        .inner_size(260.0, 44.0)
        .decorations(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .focused(false)
        .shadow(false)
        .visible(false)
        .build();
    match built {
        Ok(window) => {
            #[cfg(windows)]
            if let Ok(hwnd) = window.hwnd() {
                hud_native::prepare(hwnd.0 as _);
            }
            #[cfg(not(windows))]
            let _ = window;
        }
        Err(e) => crate::log::error(format!("Dictation: could not create the indicator ({e}).")),
    }
}

fn hud_show(app: &AppHandle, mode: &str, text: &str) {
    let _ = app.emit_to(HUD, "hud", json!({"mode": mode, "text": text}));
    if let Some(window) = app.get_webview_window(HUD) {
        #[cfg(windows)]
        if let Ok(hwnd) = window.hwnd() {
            hud_native::show(hwnd.0 as _);
        }
        #[cfg(not(windows))]
        let _ = window.show();
    }
}

fn hud_hide(app: &AppHandle) {
    if let Some(window) = app.get_webview_window(HUD) {
        let _ = window.hide();
    }
}

#[cfg(windows)]
mod hud_native {
    use windows_sys::Win32::Foundation::{HWND, RECT};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetWindowLongPtrW, GetWindowRect, SetWindowLongPtrW, SetWindowPos, ShowWindow, SystemParametersInfoW, GWL_EXSTYLE,
        HWND_TOPMOST, SPI_GETWORKAREA, SWP_NOACTIVATE, SWP_NOSIZE, SW_SHOWNOACTIVATE, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
        WS_EX_TOPMOST,
    };

    pub fn prepare(hwnd: HWND) {
        unsafe {
            let style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
            SetWindowLongPtrW(
                hwnd,
                GWL_EXSTYLE,
                style | (WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST) as isize,
            );
        }
    }

    /// Bottom centre of the main screen's work area (above the taskbar), without activating it.
    pub fn show(hwnd: HWND) {
        unsafe {
            let mut area = RECT {
                left: 0,
                top: 0,
                right: 0,
                bottom: 0,
            };
            let mut own = area;
            SystemParametersInfoW(SPI_GETWORKAREA, 0, &mut area as *mut _ as *mut core::ffi::c_void, 0);
            GetWindowRect(hwnd, &mut own);
            let (w, h) = (own.right - own.left, own.bottom - own.top);
            let x = area.left + (area.right - area.left - w) / 2;
            let y = area.bottom - h - 24;
            SetWindowPos(hwnd, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
            ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        }
    }
}

// MARK: - The controller

enum Phase {
    Idle,
    Listening {
        capture: MicCapture,
        pressed: Instant,
        hands_free: bool,
    },
    Finishing,
}

pub struct Dictation {
    phase: Mutex<Phase>,
    /// The shortcut was pressed while the previous dictation was being finished.
    start_when_done: AtomicBool,
    /// Counts dictations, so the 10-minute limit never stops a newer one.
    generation: std::sync::atomic::AtomicU64,
    hotkey: Mutex<Option<crate::winput::Hotkey>>,
}

impl Default for Dictation {
    fn default() -> Self {
        Dictation {
            phase: Mutex::new(Phase::Idle),
            start_when_done: AtomicBool::new(false),
            generation: std::sync::atomic::AtomicU64::new(0),
            hotkey: Mutex::new(None),
        }
    }
}

/// Registers (or re-registers) the shortcut from the settings. Returns why it could not, if not.
pub fn apply_settings(app: &AppHandle, settings: &crate::settings::Settings) -> Result<(), String> {
    let state = app.state::<Dictation>();
    let mut hotkey = state.hotkey.lock().unwrap_or_else(|e| e.into_inner());
    *hotkey = None; // unregisters the old one
    if !settings.dictation_enabled {
        crate::log::info("Dictation: off.");
        return Ok(());
    }
    let shortcut = Shortcut::parse(&settings.dictation_shortcut)?;
    let handle = app.clone();
    match crate::winput::register(&shortcut, move |event| {
        let app = handle.clone();
        match event {
            crate::winput::KeyEvent::Pressed => key_down(&app),
            crate::winput::KeyEvent::Released => key_up(&app),
        }
    }) {
        Ok(h) => {
            *hotkey = Some(h);
            crate::log::info(format!("Dictation: shortcut {shortcut} ready."));
            Ok(())
        }
        Err(e) => {
            crate::log::error(format!("Dictation: could not register {shortcut} ({e})."));
            Err(format!(
                "o atalho {shortcut} não pôde ser registrado (outro aplicativo já deve usá-lo): escolha outro em Configurações"
            ))
        }
    }
}

fn key_down(app: &AppHandle) {
    let state = app.state::<Dictation>();
    let phase = state.phase.lock().unwrap_or_else(|e| e.into_inner());
    match &*phase {
        Phase::Idle => {
            drop(phase);
            start(app);
        }
        Phase::Listening { hands_free: true, .. } => {
            drop(phase);
            stop(app, "tapped again");
        }
        Phase::Finishing => {
            state.start_when_done.store(true, Ordering::Relaxed);
        }
        Phase::Listening { .. } => {}
    }
}

fn key_up(app: &AppHandle) {
    let state = app.state::<Dictation>();
    let mut phase = state.phase.lock().unwrap_or_else(|e| e.into_inner());
    if let Phase::Listening {
        capture,
        pressed,
        hands_free,
    } = &mut *phase
    {
        if *hands_free {
            return;
        }
        let held = pressed.elapsed().as_secs_f64();
        if rules::is_tap(held, capture.sent_sound()) {
            *hands_free = true;
            drop(phase);
            crate::log::info(format!(
                "Dictation: quick tap ({held:.2} s), so it keeps listening until the shortcut is pressed again."
            ));
            hud_show(app, "handsfree", "Ouvindo… toque o atalho de novo para parar");
        } else {
            drop(phase);
            stop(app, "released");
        }
    }
}

fn start(app: &AppHandle) {
    if !crate::engine::model_ready() {
        crate::app::notify_from(app, "Ditado", "Baixe o modelo de fala em Configurações antes de ditar.");
        return;
    }
    let folder = crate::paths::data_dir().join("dictation");
    let _ = std::fs::create_dir_all(&folder);
    let path = folder.join(format!("dictation-{}.wav", chrono::Local::now().format("%Y%m%d-%H%M%S")));
    let capture = match MicCapture::start(path) {
        Ok(c) => c,
        Err(e) => {
            crate::log::error(format!("Dictation: could not use the microphone ({e})."));
            crate::app::notify_from(app, "Ditado", &format!("O ditado não conseguiu usar o microfone ({e})."));
            return;
        }
    };
    let state = app.state::<Dictation>();
    let generation = state.generation.fetch_add(1, Ordering::Relaxed) + 1;
    *state.phase.lock().unwrap_or_else(|e| e.into_inner()) = Phase::Listening {
        capture,
        pressed: Instant::now(),
        hands_free: false,
    };
    hud_show(app, "listening", "Ouvindo…");
    let handle = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs_f64(rules::MAX_SECONDS));
        let state = handle.state::<Dictation>();
        if state.generation.load(Ordering::Relaxed) == generation {
            stop(&handle, "10-minute limit");
        }
    });
}

fn stop(app: &AppHandle, why: &str) {
    let state = app.state::<Dictation>();
    let mut phase = state.phase.lock().unwrap_or_else(|e| e.into_inner());
    let Phase::Listening {
        capture,
        pressed,
        hands_free,
    } = std::mem::replace(&mut *phase, Phase::Finishing)
    else {
        return;
    };
    drop(phase);
    let stopped = Instant::now();
    let sent_sound = capture.sent_sound();
    let path = capture.path.clone();
    let recorded = capture.stop();
    crate::log::info(format!(
        "Dictation stopped after {:.1} s ({}, {why}).",
        pressed.elapsed().as_secs_f64(),
        if hands_free { "hands-free" } else { "held" }
    ));
    if !sent_sound {
        crate::log::info("Dictation: the microphone sent only silence.");
    }
    hud_show(app, "writing", "Escrevendo…");
    let handle = app.clone();
    std::thread::spawn(move || {
        let settings = crate::app::current_settings(&handle);
        let result = recorded.and_then(|seconds| finish(&path, seconds, stopped, &settings));
        let _ = std::fs::remove_file(&path);
        match result {
            Ok(Delivered::Pasted) | Ok(Delivered::Nothing) => {}
            Ok(Delivered::Copied(reason)) => crate::app::notify_from(
                &handle,
                "Ditado copiado",
                &format!("Não deu para colar ({reason}). O texto está na área de transferência: use Ctrl+V."),
            ),
            Err(e) => {
                crate::log::error(format!("Dictation failed: {e}"));
                crate::app::notify_from(&handle, "Ditado", &format!("O ditado falhou: {e}"));
            }
        }
        ready(&handle);
    });
}

fn ready(app: &AppHandle) {
    let state = app.state::<Dictation>();
    *state.phase.lock().unwrap_or_else(|e| e.into_inner()) = Phase::Idle;
    hud_hide(app);
    if state.start_when_done.swap(false, Ordering::Relaxed) {
        start(app);
    }
}

pub enum Delivered {
    Pasted,
    /// Left on the clipboard, with the reason it could not be pasted.
    Copied(String),
    Nothing,
}

/// Transcribes, corrects, maybe cleans up, and pastes. Public for `Prosa --dictate`.
pub fn finish(
    path: &std::path::Path,
    seconds: f64,
    stopped: Instant,
    settings: &crate::settings::Settings,
) -> Result<Delivered, String> {
    let text = transcribe(path, seconds, &settings.language)?;
    crate::log::info(format!(
        "Measurement: dictation of {seconds:.1} s, text ready {:.2} s after stopping ({} words).",
        stopped.elapsed().as_secs_f64(),
        text.split_whitespace().count()
    ));
    if text.is_empty() {
        crate::log::info("Dictation: nothing was recognized.");
        return Ok(Delivered::Nothing);
    }
    let text = if settings.dictation_clean_up {
        clean_up(&text, settings).unwrap_or(text)
    } else {
        text
    };
    match crate::winput::paste(&text) {
        Ok(()) => {
            crate::log::info(format!(
                "Dictation: {} words pasted {:.2} s after stopping.",
                text.split_whitespace().count(),
                stopped.elapsed().as_secs_f64()
            ));
            Ok(Delivered::Pasted)
        }
        Err(reason) => {
            crate::log::info(format!(
                "Dictation: not pasted ({reason}); the text was left on the clipboard."
            ));
            Ok(Delivered::Copied(reason))
        }
    }
}

/// The recognized text of a dictation WAV, with the glossary's corrections.
pub fn transcribe(path: &std::path::Path, seconds: f64, language: &str) -> Result<String, String> {
    if seconds < 0.3 {
        return Ok(String::new());
    }
    let relative = crate::engine::relative_to_data(path).ok_or("the dictation is outside the data folder")?;
    let result = crate::engine::transcribe(&relative, language, seconds, crate::machine::dictation_threads(), |_| {})?;
    let words: Vec<&str> = result.phrase.words.iter().map(|w| w.text.as_str()).collect();
    let raw = rules::one_line(&words);
    let glossary = std::fs::read_to_string(crate::paths::glossary_file())
        .map(|t| prosa_core::glossary::Glossary::parse(&t))
        .unwrap_or_default();
    Ok(glossary.apply(&raw))
}

/// The AI clean-up, or None to paste the text as it is: no AI chosen, it failed or took too long,
/// or the person typed or clicked meanwhile (they moved on; the text must not wait for the AI).
fn clean_up(text: &str, settings: &crate::settings::Settings) -> Option<String> {
    let engine = match crate::ai::connection(settings) {
        Ok(Some(e)) => e,
        Ok(None) => return None,
        Err(e) => {
            crate::log::info(format!("Dictation: no clean-up ({e})."));
            return None;
        }
    };
    crate::winput::wait_for_modifiers_released(Duration::from_secs(1));
    let before = crate::winput::last_input_tick();
    let started = Instant::now();
    let (tx, rx) = mpsc::channel();
    let original = text.to_string();
    let strings = prosa_core::strings::for_code(&settings.language);
    let glossary: Vec<String> = std::fs::read_to_string(crate::paths::glossary_file())
        .map(|t| prosa_core::glossary::Glossary::parse(&t).terms)
        .unwrap_or_default();
    std::thread::spawn(move || {
        let _ = tx.send(crate::ai::clean_up_dictation(
            &engine,
            &original,
            strings.language_name,
            &glossary,
        ));
    });
    let limit = Duration::from_secs(rules::CLEAN_UP_TIMEOUT_SECONDS);
    loop {
        match rx.recv_timeout(Duration::from_millis(100)) {
            Ok(Ok(cleaned)) => {
                crate::log::info(format!("Dictation: AI clean-up in {:.1} s.", started.elapsed().as_secs_f64()));
                return Some(cleaned);
            }
            Ok(Err(e)) => {
                crate::log::error(format!("Dictation: clean-up failed, pasting the text without it ({e})."));
                return None;
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => return None,
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
        if crate::winput::last_input_tick() != before {
            crate::log::info("Dictation: AI clean-up dropped (you typed or clicked meanwhile).");
            return None;
        }
        if started.elapsed() > limit {
            crate::log::info("Dictation: AI clean-up took too long, pasting the text without it.");
            return None;
        }
    }
}

/// For CI and support: `Prosa --dictate <wav>` transcribes a WAV inside %LOCALAPPDATA%\Prosa as
/// a dictation and pastes it into the app in front, timing it from "stop".
pub fn cli(wav: &std::path::Path) -> Result<String, String> {
    let settings = crate::settings::Settings::load();
    let wav = std::fs::canonicalize(wav).map_err(|e| e.to_string())?;
    let data = std::fs::canonicalize(crate::paths::data_dir()).map_err(|e| e.to_string())?;
    let inside = wav
        .strip_prefix(&data)
        .map_err(|_| "the WAV must be inside %LOCALAPPDATA%\\Prosa")?;
    let path = crate::paths::data_dir().join(inside);
    let (seconds, _) = crate::wav::measure(&path)?;
    let stopped = Instant::now();
    let text = transcribe(&path, seconds, &settings.language)?;
    let ready = stopped.elapsed().as_secs_f64();
    Ok(format!(
        "audio={seconds:.1} ready={ready:.2} words={} text={text}",
        text.split_whitespace().count()
    ))
}

/// For CI: `Prosa --paste <text>` pastes into the app in front the way dictation does.
pub fn paste_cli(text: &str) -> Result<String, String> {
    crate::winput::paste(text)?;
    // Wait for the clipboard to be given back before exiting.
    std::thread::sleep(Duration::from_millis(1200));
    Ok("pasted".into())
}
