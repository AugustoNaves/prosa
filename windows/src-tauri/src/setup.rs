//! What the first-run steps and Settings use to check things on the spot (Onboarding.swift on the
//! Mac): the microphone and the computer's sound, opening with Windows, logging in to Claude Code,
//! and a real summary of an invented two-line meeting.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use std::sync::mpsc;
use std::time::{Duration, Instant};

/// The loudest moment (0 to 1) heard from the microphone ("mic") or from what the computer plays
/// ("system", WASAPI loopback of the default output) during `seconds`. `level(0..1)` is called
/// about ten times a second, for the meter. Nothing is saved.
pub fn level_test(kind: &str, seconds: f64, level: &dyn Fn(f32)) -> Result<(String, f32), String> {
    let host = cpal::default_host();
    let system = kind == "system";
    let device = if system {
        host.default_output_device()
    } else {
        host.default_input_device()
    };
    let Some(device) = device else {
        return Err(if system {
            "o Windows não tem uma saída de som escolhida".into()
        } else {
            "o Windows não encontrou um microfone".into()
        });
    };
    let name = device.name().unwrap_or_else(|_| "?".into());
    let supported = if system {
        device.default_output_config()
    } else {
        device.default_input_config()
    }
    .map_err(|e| format!("não foi possível abrir \"{name}\" ({e})"))?;
    let format = supported.sample_format();
    let config: cpal::StreamConfig = supported.config();
    let channels = config.channels.max(1) as usize;
    let (tx, rx) = mpsc::channel::<f32>();
    let stream = device
        .build_input_stream_raw(
            &config,
            format,
            move |data: &cpal::Data, _: &cpal::InputCallbackInfo| {
                let peak = crate::audio::to_mono(data, channels).iter().fold(0f32, |m, s| m.max(s.abs()));
                let _ = tx.send(peak);
            },
            |err| crate::log::error(format!("Level test: stream error: {err}")),
            None,
        )
        .map_err(|e| access_hint(system, &name, &e.to_string()))?;
    stream.play().map_err(|e| access_hint(system, &name, &e.to_string()))?;
    let started = Instant::now();
    let mut loudest = 0f32;
    let mut window = 0f32;
    let mut last = Instant::now();
    while started.elapsed() < Duration::from_secs_f64(seconds) {
        if let Ok(peak) = rx.recv_timeout(Duration::from_millis(50)) {
            window = window.max(peak);
            loudest = loudest.max(peak);
        }
        if last.elapsed() >= Duration::from_millis(100) {
            level(window.min(1.0));
            window = 0.0;
            last = Instant::now();
        }
    }
    drop(stream);
    crate::log::info(format!(
        "Level test ({kind}) on \"{name}\": loudest {loudest:.3} in {seconds:.0} s."
    ));
    Ok((name, loudest.min(1.0)))
}

fn access_hint(system: bool, name: &str, error: &str) -> String {
    if system {
        format!("não foi possível ouvir o som do computador em \"{name}\" ({error})")
    } else {
        format!(
            "não foi possível abrir o microfone \"{name}\" ({error}). Confira em Configurações do Windows > Privacidade > Microfone se os aplicativos da área de trabalho podem usar o microfone"
        )
    }
}

// MARK: - Open with Windows

const RUN_KEY: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const RUN_VALUE: &str = "Prosa";

#[cfg(windows)]
pub fn autostart() -> bool {
    use winreg::enums::HKEY_CURRENT_USER;
    winreg::RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey(RUN_KEY)
        .and_then(|k| k.get_value::<String, _>(RUN_VALUE))
        .is_ok()
}

/// Per user (HKCU), like the installer: no administrator password.
#[cfg(windows)]
pub fn set_autostart(on: bool) -> Result<(), String> {
    use winreg::enums::HKEY_CURRENT_USER;
    let (key, _) = winreg::RegKey::predef(HKEY_CURRENT_USER)
        .create_subkey(RUN_KEY)
        .map_err(|e| e.to_string())?;
    if on {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        key.set_value(RUN_VALUE, &format!("\"{}\"", exe.display()))
            .map_err(|e| e.to_string())?;
    } else {
        let _ = key.delete_value(RUN_VALUE);
    }
    crate::log::info(format!("Open with Windows: {}.", if on { "on" } else { "off" }));
    Ok(())
}

#[cfg(not(windows))]
pub fn autostart() -> bool {
    false
}

#[cfg(not(windows))]
pub fn set_autostart(_on: bool) -> Result<(), String> {
    let _ = (RUN_KEY, RUN_VALUE);
    Err("only on Windows".into())
}

// MARK: - Claude Code login

/// Opens a PowerShell window that runs `claude auth login` for the chosen account folder, by the
/// program's full path: the official installer does not add Claude Code to the PATH, so a typed
/// `claude` may not be found. The person logs in there, in their browser.
pub fn open_claude_login(config_dir: &str) -> Result<(), String> {
    let exe = crate::cli_ai::find_claude().ok_or(crate::ai::CLAUDE_MISSING)?;
    let script = format!(
        "Write-Host 'Entre na sua conta Claude no navegador que vai abrir. Depois, feche esta janela e volte ao Prosa.'; & '{}' auth login",
        exe.display().to_string().replace('\'', "''")
    );
    let mut command = std::process::Command::new("powershell.exe");
    command.args(["-NoExit", "-NoProfile", "-Command", &script]);
    for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN"] {
        command.env_remove(key);
    }
    if config_dir.trim().is_empty() {
        command.env_remove("CLAUDE_CONFIG_DIR");
    } else {
        command.env("CLAUDE_CONFIG_DIR", config_dir.trim());
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0000_0010); // CREATE_NEW_CONSOLE
    }
    command
        .spawn()
        .map_err(|e| format!("não foi possível abrir o PowerShell ({e})"))?;
    crate::log::info("Claude Code: login window opened.");
    Ok(())
}

// MARK: - The summary test

/// An invented two-person meeting, in the chosen language's minutes format.
const SAMPLE: &str = "**[00:00:02] [Você]:** Bom dia. Vamos combinar a revisão do material de treinamento?\n\n**[00:00:07] [Reunião]:** Sim. Eu termino o rascunho até quinta e mando para todo mundo.\n\n**[00:00:13] [Você]:** Ótimo. Então a revisão fica para sexta de manhã.";

pub struct Tested {
    pub label: String,
    pub seconds: f64,
    pub summary: String,
}

/// Writes the minutes of `SAMPLE` exactly as after a meeting, with the chosen AI.
pub fn test_summary(settings: &crate::settings::Settings) -> Result<Tested, String> {
    let engine = match crate::ai::connection(settings) {
        Ok(Some(e)) => e,
        Ok(None) => return Err("escolha uma IA primeiro".into()),
        Err(e) => return Err(e),
    };
    let strings = prosa_core::strings::for_code(&settings.language);
    let started = Instant::now();
    crate::log::info(format!("Summary test with {}.", engine.label()));
    let minutes = crate::ai::generate(
        &engine,
        SAMPLE,
        "Meeting date: today. Approximate duration: 15 s.",
        strings,
        &[],
    )
    .inspect_err(|e| crate::log::error(format!("Summary test failed: {e}")))?;
    let seconds = started.elapsed().as_secs_f64();
    crate::log::info(format!("Summary test passed in {seconds:.1} s."));
    Ok(Tested {
        label: engine.label(),
        seconds,
        summary: minutes.summary,
    })
}
