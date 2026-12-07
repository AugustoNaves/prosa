//! The tray icon, its menu, the settings window and the work queue (AppDelegate.swift).

use crate::audio::Recording;
use crate::session::{self, Meta};
use crate::settings::Settings;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::mpsc::{self, Sender};
use std::sync::Mutex;
use std::time::Instant;
use tauri::image::Image;
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WebviewUrl, WebviewWindowBuilder, Wry};
use tauri_plugin_notification::NotificationExt;

const TRAY: &str = "main";
const IDLE_ICON: &[u8] = include_bytes!("../icons/tray-idle.png");
const RECORDING_ICON: &[u8] = include_bytes!("../icons/tray-recording.png");

struct Active {
    recording: Recording,
    dir: PathBuf,
    meta: Meta,
    started: Instant,
}

#[derive(Default)]
struct Inner {
    active: Option<Active>,
    /// Starting or stopping right now (the menu ignores clicks meanwhile).
    switching: bool,
    processing: Option<String>,
    last_minutes: Option<PathBuf>,
    downloading: bool,
}

pub struct State {
    inner: Mutex<Inner>,
    settings: Mutex<Settings>,
    queue: Mutex<Sender<PathBuf>>,
}

struct Items {
    status: MenuItem<Wry>,
    toggle: MenuItem<Wry>,
    last: MenuItem<Wry>,
    pending: MenuItem<Wry>,
}

pub fn run() {
    crate::log::install_panic_hook();
    crate::log::info(format!(
        "Prosa {} started on {}.",
        env!("CARGO_PKG_VERSION"),
        crate::machine::describe()
    ));
    let settings = Settings::load();
    let (queue_tx, queue_rx) = mpsc::channel::<PathBuf>();

    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| open_settings(app)))
        .plugin(tauri_plugin_notification::init())
        .manage(crate::dictation::Dictation::default())
        .manage(State {
            inner: Mutex::new(Inner::default()),
            settings: Mutex::new(settings),
            queue: Mutex::new(queue_tx),
        })
        .invoke_handler(tauri::generate_handler![
            get_state,
            save_settings,
            set_key,
            download_model,
            test_ai,
            cli_status,
            open_path,
            finish_onboarding,
            cancel_dictation,
            level_test,
            set_autostart,
            claude_login,
            test_summary,
            dictation_pause,
            set_dictation_shortcut
        ])
        .setup(move |app| {
            let handle = app.handle().clone();
            build_tray(&handle)?;
            start_worker(handle.clone(), queue_rx);
            start_clock(handle.clone());
            crate::dictation::create_hud(&handle);
            let dictation_settings = current_settings(&handle);
            if let Err(e) = crate::dictation::apply_settings(&handle, &dictation_settings) {
                notify(&handle, "Ditado", &e);
            }
            refresh_pending(&handle);
            let first_run = !handle
                .state::<State>()
                .settings
                .lock()
                .map(|s| s.onboarding_done)
                .unwrap_or(true);
            if first_run || !crate::engine::model_ready() {
                open_settings(&handle);
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("could not start Prosa");

    app.run(|handle, event| match event {
        // Closing the settings window must not quit: Prosa lives in the tray.
        RunEvent::ExitRequested { api, code, .. } if code.is_none() => api.prevent_exit(),
        RunEvent::Exit => stop_on_exit(handle),
        _ => {}
    });
}

fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let status = MenuItem::with_id(app, "status", "Prosa: pronto para gravar", false, None::<&str>)?;
    let toggle = MenuItem::with_id(app, "toggle", "Iniciar gravação", true, None::<&str>)?;
    let last = MenuItem::with_id(app, "last", "Abrir a última ata", false, None::<&str>)?;
    let folder = MenuItem::with_id(app, "folder", "Abrir a pasta das atas", true, None::<&str>)?;
    let pending = MenuItem::with_id(app, "pending", "Processar gravações pendentes", false, None::<&str>)?;
    let settings = MenuItem::with_id(app, "settings", "Configurações…", true, None::<&str>)?;
    let cancel = MenuItem::with_id(app, "cancel-dictation", "Cancelar o ditado", true, None::<&str>)?;
    let log = MenuItem::with_id(app, "log", "Abrir o registro de eventos", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Sair", true, None::<&str>)?;
    let menu = Menu::with_items(
        app,
        &[
            &status,
            &PredefinedMenuItem::separator(app)?,
            &toggle,
            &PredefinedMenuItem::separator(app)?,
            &last,
            &folder,
            &pending,
            &cancel,
            &PredefinedMenuItem::separator(app)?,
            &settings,
            &log,
            &quit,
        ],
    )?;
    TrayIconBuilder::with_id(TRAY)
        .icon(Image::from_bytes(IDLE_ICON)?)
        .tooltip("Prosa: pronto para gravar")
        .menu(&menu)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "toggle" => toggle_recording(app),
            "last" => {
                let last = app.state::<State>().inner.lock().ok().and_then(|i| i.last_minutes.clone());
                if let Some(path) = last {
                    open_in_system(&path);
                }
            }
            "folder" => {
                let _ = std::fs::create_dir_all(crate::paths::minutes_dir());
                open_in_system(&crate::paths::minutes_dir());
            }
            "pending" => process_pending(app),
            "cancel-dictation" => crate::dictation::cancel(app),
            "settings" => open_settings(app),
            "log" => open_in_system(&crate::paths::log_file()),
            "quit" => app.exit(0),
            _ => {}
        })
        .build(app)?;
    app.manage(Items {
        status,
        toggle,
        last,
        pending,
    });
    Ok(())
}

fn set_status(app: &AppHandle, text: &str) {
    if let Some(items) = app.try_state::<Items>() {
        let _ = items.status.set_text(text);
    }
    if let Some(tray) = app.tray_by_id(TRAY) {
        let _ = tray.set_tooltip(Some(text));
    }
}

fn idle_status(app: &AppHandle) {
    let state = app.state::<State>();
    let text = match state.inner.lock().ok().and_then(|i| i.processing.clone()) {
        Some(p) => p,
        None => "Prosa: pronto para gravar".to_string(),
    };
    set_status(app, &text);
}

fn notify(app: &AppHandle, title: &str, body: &str) {
    let _ = app.notification().builder().title(title).body(body).show();
}

pub(crate) fn notify_from(app: &AppHandle, title: &str, body: &str) {
    notify(app, title, body);
}

/// The settings as last saved.
pub(crate) fn current_settings(app: &AppHandle) -> Settings {
    app.state::<State>()
        .settings
        .lock()
        .map(|s| s.clone())
        .unwrap_or_else(|_| Settings::load())
}

// MARK: - Recording

fn toggle_recording(app: &AppHandle) {
    let state = app.state::<State>();
    let mut inner = match state.inner.lock() {
        Ok(i) => i,
        Err(_) => return,
    };
    if inner.switching {
        return;
    }
    inner.switching = true;
    let active = inner.active.take();
    drop(inner);
    let app = app.clone();
    std::thread::spawn(move || {
        match active {
            None => start_recording(&app),
            Some(active) => stop_recording(&app, active),
        }
        if let Ok(mut inner) = app.state::<State>().inner.lock() {
            inner.switching = false;
        }
    });
}

fn start_recording(app: &AppHandle) {
    let language = app
        .state::<State>()
        .settings
        .lock()
        .map(|s| s.language.clone())
        .unwrap_or_else(|_| "pt".into());
    let (dir, meta) = match session::create(&language) {
        Ok(x) => x,
        Err(e) => {
            crate::log::error(format!("Could not start: {e}"));
            notify(app, "Prosa não conseguiu gravar", &e);
            return;
        }
    };
    match Recording::start(&dir) {
        Ok(recording) => {
            crate::log::info(format!("Recording started (language {language})."));
            if let Ok(mut inner) = app.state::<State>().inner.lock() {
                inner.active = Some(Active {
                    recording,
                    dir,
                    meta,
                    started: Instant::now(),
                });
            }
            if let Some(items) = app.try_state::<Items>() {
                let _ = items.toggle.set_text("Parar e gerar a ata");
            }
            if let Some(tray) = app.tray_by_id(TRAY) {
                if let Ok(icon) = Image::from_bytes(RECORDING_ICON) {
                    let _ = tray.set_icon(Some(icon));
                }
            }
            set_status(app, "Gravando 00:00:00");
            notify(
                app,
                "Prosa está gravando",
                "Microfone e som do computador. Para parar, use o ícone do Prosa na bandeja.",
            );
            if !crate::engine::model_ready() {
                notify(
                    app,
                    "Falta o modelo de fala",
                    "Baixe o modelo em Configurações antes de parar a gravação, para a ata ser escrita.",
                );
                open_settings(app);
            }
        }
        Err(e) => {
            crate::log::error(format!("Could not start recording: {e}"));
            let _ = std::fs::remove_dir_all(&dir);
            notify(app, "Prosa não conseguiu gravar", &e);
        }
    }
}

fn stop_recording(app: &AppHandle, active: Active) {
    let Active {
        recording,
        dir,
        mut meta,
        started,
    } = active;
    set_status(app, "Encerrando a gravação…");
    let result = recording.stop();
    meta.end = Some(chrono::Local::now());
    match &result {
        Ok(summary) => {
            crate::log::info(format!(
                "Recording stopped after {:.0} s. Microphone \"{}\": {:.1} s, peak {:.3}, {:.1} s of silence added, {:.1} s cut. System \"{}\": {:.1} s, peak {:.3}, {:.1} s of silence added, {:.1} s cut. Streams reopened {} time(s).",
                started.elapsed().as_secs_f64(),
                summary.mic_device, summary.mic.seconds(), summary.mic.peak,
                summary.mic.silence_added as f64 / 16000.0, summary.mic.cut as f64 / 16000.0,
                summary.system_device, summary.system.seconds(), summary.system.peak,
                summary.system.silence_added as f64 / 16000.0, summary.system.cut as f64 / 16000.0,
                summary.reopened
            ));
            meta.warnings.extend(summary.warnings.iter().cloned());
        }
        Err(e) => crate::log::error(format!("Recording ended with an error: {e}")),
    }
    let _ = meta.save(&dir);
    if let Some(items) = app.try_state::<Items>() {
        let _ = items.toggle.set_text("Iniciar gravação");
    }
    if let Some(tray) = app.tray_by_id(TRAY) {
        if let Ok(icon) = Image::from_bytes(IDLE_ICON) {
            let _ = tray.set_icon(Some(icon));
        }
    }
    let _ = app.state::<State>().queue.lock().map(|q| q.send(dir));
    idle_status(app);
}

fn stop_on_exit(app: &AppHandle) {
    let active = app.state::<State>().inner.lock().ok().and_then(|mut i| i.active.take());
    if let Some(active) = active {
        crate::log::info("Quitting while recording: the recording is kept as pending.");
        let Active {
            recording,
            dir,
            mut meta,
            ..
        } = active;
        let _ = recording.stop();
        meta.end = Some(chrono::Local::now());
        let _ = meta.save(&dir);
    }
    crate::log::info("Prosa closed.");
}

/// Updates the recording time in the menu and the tooltip every second.
fn start_clock(app: AppHandle) {
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_secs(1));
        let elapsed = app
            .state::<State>()
            .inner
            .lock()
            .ok()
            .and_then(|i| i.active.as_ref().map(|a| a.started.elapsed().as_secs_f64()));
        if let Some(seconds) = elapsed {
            set_status(&app, &format!("Gravando {}", prosa_core::transcript::clock(seconds)));
        }
    });
}

// MARK: - Turning recordings into minutes

fn start_worker(app: AppHandle, queue: mpsc::Receiver<PathBuf>) {
    std::thread::Builder::new()
        .name("minutes".into())
        .spawn(move || {
            for dir in queue {
                if !dir.exists() {
                    continue;
                }
                let settings = app.state::<State>().settings.lock().map(|s| s.clone()).unwrap_or_default();
                let report = |text: String| {
                    let text = format!("Prosa: {text}");
                    if let Ok(mut inner) = app.state::<State>().inner.lock() {
                        inner.processing = Some(text.clone());
                        if inner.active.is_some() {
                            return;
                        }
                    }
                    set_status(&app, &text);
                };
                report("preparando a ata…".into());
                let result = crate::pipeline::process(&dir, &settings, &report);
                if let Ok(mut inner) = app.state::<State>().inner.lock() {
                    inner.processing = None;
                }
                match result {
                    Ok(outcome) => {
                        if let Ok(mut inner) = app.state::<State>().inner.lock() {
                            inner.last_minutes = Some(outcome.file.clone());
                        }
                        if let Some(items) = app.try_state::<Items>() {
                            let _ = items.last.set_enabled(true);
                        }
                        let body = if outcome.minutes_written {
                            "Transcrição e resumo prontos. Abra pelo ícone do Prosa: “Abrir a última ata”.".to_string()
                        } else if settings.provider == "none" {
                            "Transcrição pronta (sem resumo por IA). Abra pelo ícone do Prosa: “Abrir a última ata”.".to_string()
                        } else {
                            format!(
                                "Transcrição pronta, mas o resumo não saiu: {}. Para resolver: Configurações > Resumo por IA > “Testar o resumo”.",
                                outcome.failure.unwrap_or_default()
                            )
                        };
                        notify(&app, "Ata pronta", &body);
                    }
                    Err(e) => {
                        crate::log::error(format!("The minutes were not written: {e}. The recording was kept."));
                        notify(
                            &app,
                            "A ata não foi gerada",
                            &format!("{e}. A gravação foi guardada: use “Processar gravações pendentes”."),
                        );
                    }
                }
                refresh_pending(&app);
                idle_status(&app);
            }
        })
        .expect("worker thread");
}

fn refresh_pending(app: &AppHandle) {
    let current = app
        .state::<State>()
        .inner
        .lock()
        .ok()
        .and_then(|i| i.active.as_ref().map(|a| a.dir.clone()));
    let count = session::pending(current.as_deref()).len();
    if let Some(items) = app.try_state::<Items>() {
        let text = if count > 0 {
            format!("Processar gravações pendentes ({count})")
        } else {
            "Processar gravações pendentes".into()
        };
        let _ = items.pending.set_text(text);
        let _ = items.pending.set_enabled(count > 0);
    }
}

fn process_pending(app: &AppHandle) {
    let current = app
        .state::<State>()
        .inner
        .lock()
        .ok()
        .and_then(|i| i.active.as_ref().map(|a| a.dir.clone()));
    let pending = session::pending(current.as_deref());
    crate::log::info(format!("Processing {} pending recording(s).", pending.len()));
    if let Some(items) = app.try_state::<Items>() {
        let _ = items.pending.set_enabled(false);
    }
    if let Ok(queue) = app.state::<State>().queue.lock() {
        for dir in pending {
            let _ = queue.send(dir);
        }
    }
}

// MARK: - Settings window

fn open_settings(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("settings") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        return;
    }
    let built = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("index.html".into()))
        .title("Prosa: configurações")
        .inner_size(680.0, 820.0)
        .min_inner_size(520.0, 500.0)
        .center()
        .build();
    if let Err(e) = built {
        crate::log::error(format!("Could not open the settings window: {e}"));
    }
}

pub fn open_in_system(path: &std::path::Path) {
    #[cfg(windows)]
    let program = "explorer";
    #[cfg(target_os = "macos")]
    let program = "open";
    #[cfg(all(not(windows), not(target_os = "macos")))]
    let program = "xdg-open";
    let _ = std::process::Command::new(program).arg(path).spawn();
}

#[tauri::command]
fn get_state(state: tauri::State<'_, State>) -> Value {
    let settings = state.settings.lock().map(|s| s.clone()).unwrap_or_default();
    let downloading = state.inner.lock().map(|i| i.downloading).unwrap_or(false);
    let keys: serde_json::Map<String, Value> = crate::ai::PROVIDERS
        .iter()
        .map(|p| (p.id.to_string(), json!(crate::creds::read_key(p.id).is_some())))
        .collect();
    let providers: Vec<Value> = crate::ai::PROVIDERS
        .iter()
        .map(|p| json!({"id": p.id, "title": p.title, "needsKey": p.needs_key, "baseUrl": p.base_url, "kind": if matches!(p.id, "claude-code" | "gemini-cli") { "cli" } else if p.id == "none" { "none" } else { "http" }}))
        .collect();
    json!({
        "version": env!("CARGO_PKG_VERSION"),
        "settings": settings,
        "providers": providers,
        "keys": keys,
        "model": {"ready": crate::engine::model_ready(), "downloading": downloading, "mb": crate::engine::MODEL.approx_mb, "url": crate::engine::MODEL.url},
        "minutesDir": crate::paths::minutes_dir(),
        "onedrive": crate::paths::minutes_in_onedrive(),
        "logFile": crate::paths::log_file(),
        "autostart": crate::setup::autostart(),
    })
}

#[tauri::command]
fn save_settings(app: AppHandle, state: tauri::State<'_, State>, settings: Settings) -> Result<(), String> {
    let mut settings = settings;
    match prosa_core::dictation::Shortcut::parse(&settings.dictation_shortcut) {
        Ok(s) => settings.dictation_shortcut = s.to_string(),
        Err(e) => return Err(format!("atalho do ditado: {e}")),
    }
    if !crate::settings::LANGUAGES.contains(&settings.language.as_str()) {
        return Err("unknown language".into());
    }
    if crate::ai::provider(&settings.provider).is_none() {
        settings.provider = "none".into();
    }
    settings.save()?;
    crate::log::info(format!(
        "Settings saved: language {}, AI {}, keep audio {}, separate voices {}, dictation {} ({}, clean-up {}).",
        settings.language,
        settings.provider,
        settings.keep_audio,
        settings.separate_voices,
        settings.dictation_enabled,
        settings.dictation_shortcut,
        settings.dictation_clean_up
    ));
    let changed = state
        .settings
        .lock()
        .map(|s| s.dictation_enabled != settings.dictation_enabled || s.dictation_shortcut != settings.dictation_shortcut)
        .unwrap_or(true);
    if let Ok(mut s) = state.settings.lock() {
        *s = settings.clone();
    }
    if changed {
        crate::dictation::apply_settings(&app, &settings).map_err(|e| format!("as configurações foram salvas, mas {e}"))?;
    }
    Ok(())
}

#[tauri::command]
fn cancel_dictation(app: AppHandle) {
    crate::dictation::cancel(&app);
}

#[tauri::command]
fn finish_onboarding(state: tauri::State<'_, State>) -> Result<(), String> {
    let mut s = state.settings.lock().map_err(|e| e.to_string())?;
    s.onboarding_done = true;
    s.save()
}

#[tauri::command]
fn set_key(provider: String, key: String) -> Result<(), String> {
    if crate::ai::provider(&provider).is_none() {
        return Err("unknown provider".into());
    }
    if crate::creds::save_key(&provider, &key) {
        crate::log::info(format!(
            "Key for {provider} {}.",
            if key.trim().is_empty() {
                "removed"
            } else {
                "saved in the Credential Manager"
            }
        ));
        Ok(())
    } else {
        Err("the Windows Credential Manager did not accept the key".into())
    }
}

#[tauri::command]
fn download_model(app: AppHandle) -> Result<(), String> {
    {
        let state = app.state::<State>();
        let mut inner = state.inner.lock().map_err(|e| e.to_string())?;
        if inner.downloading {
            return Ok(());
        }
        inner.downloading = true;
    }
    std::thread::spawn(move || {
        let result = crate::engine::download_model(|done, total| {
            let _ = app.emit("model-progress", json!({"done": done, "total": total}));
        });
        if let Ok(mut inner) = app.state::<State>().inner.lock() {
            inner.downloading = false;
        }
        if let Err(e) = &result {
            crate::log::error(format!("Model download failed: {e}"));
        }
        let _ = app.emit("model-done", json!({"ok": result.is_ok(), "error": result.err()}));
    });
    Ok(())
}

#[tauri::command]
async fn test_ai(provider: String, url: String, key: String) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let p = crate::ai::provider(&provider).ok_or("unknown provider")?;
        let base = p.base_url.map(String::from).unwrap_or(url);
        let key = if key.trim().is_empty() {
            crate::creds::read_key(&provider)
        } else {
            Some(key.trim().to_string())
        };
        if p.needs_key && key.is_none() {
            return Err("cole a chave primeiro".to_string());
        }
        let models = crate::ai::list_models(&provider, base.trim(), key.as_deref())?;
        crate::log::info(format!("AI check for {provider}: {} models listed.", models.len()));
        Ok(json!({"models": models, "suggested": crate::ai::suggested_model(&provider, &models)}))
    })
    .await
    .map_err(|e| e.to_string())?
}

/// The command-line AI in use: installed or not, which account, how to log in.
/// Sends no text anywhere: `claude auth status` and `agy models` only.
#[tauri::command]
async fn cli_status(provider: String, folder: String) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || match provider.as_str() {
        "claude-code" => {
            let login = crate::cli_ai::claude_login_command(&folder, crate::cli_ai::find_claude().as_deref());
            match crate::cli_ai::claude_account(&folder) {
                None => {
                    let message = if crate::cli_ai::claude_cmd_only() { crate::ai::CLAUDE_NPM_ONLY } else { crate::ai::CLAUDE_MISSING };
                    Ok(json!({"installed": false, "message": message, "installCommand": "irm https://claude.ai/install.ps1 | iex", "loginCommand": login}))
                }
                Some(Err(e)) => Ok(json!({"installed": true, "loggedIn": false, "message": e, "loginCommand": login})),
                Some(Ok(account)) => {
                    crate::log::info(format!("Claude Code account check: logged in {}, method {}.", account.logged_in, account.method));
                    Ok(json!({"installed": true, "account": account, "loggedIn": account.logged_in, "loginCommand": login}))
                }
            }
        }
        "gemini-cli" => {
            let Some(exe) = crate::cli_ai::find_agy() else {
                return Ok(json!({"installed": false, "message": crate::ai::AGY_MISSING, "installCommand": "irm https://antigravity.google/cli/install.ps1 | iex", "loginCommand": "agy"}));
            };
            match crate::cli_ai::agy_models(&exe) {
                Ok(models) => {
                    crate::log::info(format!("Antigravity check: {} models listed.", models.len()));
                    let list: Vec<Value> = models.iter().map(|(id, label)| json!({"id": id, "label": label})).collect();
                    Ok(json!({"installed": true, "loggedIn": true, "models": list, "loginCommand": "agy"}))
                }
                Err(e) => Ok(json!({"installed": true, "loggedIn": false, "message": e, "loginCommand": "agy"})),
            }
        }
        _ => Err("unknown provider".to_string()),
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
fn open_path(which: String) {
    let path = match which.as_str() {
        "minutes" => {
            let _ = std::fs::create_dir_all(crate::paths::minutes_dir());
            crate::paths::minutes_dir()
        }
        "log" => crate::paths::log_file(),
        "logs" => crate::paths::logs_dir(),
        // Windows settings pages, for the microphone and sound steps.
        "sound" => PathBuf::from("ms-settings:sound"),
        "mic-privacy" => PathBuf::from("ms-settings:privacy-microphone"),
        _ => return,
    };
    open_in_system(&path);
}

/// The loudest sound heard in a few seconds, from the microphone or from what the computer plays;
/// the meter follows the "level" event. Nothing is recorded to disk.
#[tauri::command]
async fn level_test(app: AppHandle, kind: String, seconds: f64) -> Result<Value, String> {
    if kind != "mic" && kind != "system" {
        return Err("unknown kind".into());
    }
    let seconds = seconds.clamp(1.0, 10.0);
    tauri::async_runtime::spawn_blocking(move || {
        let emit = |level: f32| {
            let _ = app.emit("level", json!({"kind": kind, "level": level}));
        };
        let (device, loudest) = crate::setup::level_test(&kind, seconds, &emit)?;
        Ok(json!({"device": device, "loudest": loudest}))
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
fn set_autostart(on: bool) -> Result<(), String> {
    crate::setup::set_autostart(on)
}

#[tauri::command]
fn claude_login(folder: String) -> Result<(), String> {
    crate::setup::open_claude_login(&folder)
}

/// A real summary of an invented meeting with the AI in `settings` (not yet saved, perhaps).
#[tauri::command]
async fn test_summary(settings: Settings) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let t = crate::setup::test_summary(&settings)?;
        Ok(json!({"label": t.label, "seconds": t.seconds, "summary": t.summary}))
    })
    .await
    .map_err(|e| e.to_string())?
}

/// While the shortcut is being recorded, the registered one must let the keys through.
#[tauri::command]
fn dictation_pause(app: AppHandle, paused: bool) -> Result<(), String> {
    if paused {
        crate::dictation::pause(&app);
        Ok(())
    } else {
        crate::dictation::apply_settings(&app, &current_settings(&app))
    }
}

/// Records a new dictation shortcut: checked, registered (so another app using it shows up now),
/// then saved. On failure the previous one stays.
#[tauri::command]
fn set_dictation_shortcut(app: AppHandle, state: tauri::State<'_, State>, shortcut: String) -> Result<String, String> {
    let parsed = prosa_core::dictation::Shortcut::parse(&shortcut)?;
    let mut settings = current_settings(&app);
    let previous = settings.clone();
    settings.dictation_shortcut = parsed.to_string();
    settings.dictation_enabled = true;
    if let Err(e) = crate::dictation::apply_settings(&app, &settings) {
        let _ = crate::dictation::apply_settings(&app, &previous);
        return Err(e);
    }
    settings.save()?;
    if let Ok(mut s) = state.settings.lock() {
        *s = settings.clone();
    }
    crate::log::info(format!("Dictation shortcut set to {}.", settings.dictation_shortcut));
    Ok(settings.dictation_shortcut)
}
