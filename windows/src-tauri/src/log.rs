//! The event log: events and errors, never what was said (section 2 of the specification).
//! %LOCALAPPDATA%\Prosa\logs\prosa.log, rotated to prosa.old.log above 5 MB.

use std::fs::OpenOptions;
use std::io::Write;
use std::sync::Mutex;

static LOCK: Mutex<()> = Mutex::new(());

fn write(level: &str, message: &str) {
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = crate::paths::log_file();
    let _ = std::fs::create_dir_all(crate::paths::logs_dir());
    if std::fs::metadata(&path).map(|m| m.len() > 5_000_000).unwrap_or(false) {
        let _ = std::fs::rename(&path, crate::paths::logs_dir().join("prosa.old.log"));
    }
    let line = format!(
        "{} [{level}] {message}\n",
        chrono::Local::now().format("%Y-%m-%d %H:%M:%S%.3f")
    );
    if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(&path) {
        let _ = file.write_all(line.as_bytes());
    }
    eprint!("{line}");
}

pub fn info(message: impl AsRef<str>) {
    write("INFO", message.as_ref());
}

pub fn error(message: impl AsRef<str>) {
    write("ERROR", message.as_ref());
}

/// Panics go to the log too, so a crash report can be sent back.
pub fn install_panic_hook() {
    std::panic::set_hook(Box::new(|info| {
        error(format!("Crash: {info}"));
    }));
}
