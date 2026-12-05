//! Where things live (section 4.3 of the specification):
//! - minutes and Glossary.md: Documents\Meeting Minutes (same folder name as on the Mac);
//! - recordings in progress, models, settings and the log: %LOCALAPPDATA%\Prosa (outside OneDrive).

use std::path::PathBuf;

pub fn data_dir() -> PathBuf {
    dirs::data_local_dir().unwrap_or_else(std::env::temp_dir).join("Prosa")
}

pub fn sessions_dir() -> PathBuf {
    data_dir().join("sessions")
}

pub fn models_dir() -> PathBuf {
    data_dir().join("models")
}

pub fn logs_dir() -> PathBuf {
    data_dir().join("logs")
}

pub fn log_file() -> PathBuf {
    logs_dir().join("prosa.log")
}

pub fn settings_file() -> PathBuf {
    data_dir().join("settings.json")
}

pub fn minutes_dir() -> PathBuf {
    dirs::document_dir()
        .or_else(dirs::home_dir)
        .unwrap_or_else(std::env::temp_dir)
        .join("Meeting Minutes")
}

pub fn audio_dir() -> PathBuf {
    minutes_dir().join("Audio")
}

pub fn glossary_file() -> PathBuf {
    minutes_dir().join("Glossary.md")
}

/// True when Documents is synced by OneDrive: the minutes then go to the person's cloud.
pub fn minutes_in_onedrive() -> bool {
    minutes_dir().to_string_lossy().to_lowercase().contains("onedrive")
}

/// The helper programs installed next to Prosa.exe (whisper-cli.exe).
pub fn helper(name: &str) -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    let dir = exe.parent().map(PathBuf::from).unwrap_or_default();
    dir.join(if cfg!(windows) {
        format!("{name}.exe")
    } else {
        name.to_string()
    })
}
