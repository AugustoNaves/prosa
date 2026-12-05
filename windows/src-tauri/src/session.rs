//! A recording on disk: %LOCALAPPDATA%\Prosa\sessions\<id>\ with mic.wav, system.wav and
//! meta.json (Recorder.swift). A session that was not turned into minutes stays there and is
//! offered again under "Processar gravações pendentes".

use chrono::{DateTime, Datelike, Local, Timelike};
use prosa_core::strings::LocalDateTime;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Meta {
    pub start: DateTime<Local>,
    #[serde(default)]
    pub end: Option<DateTime<Local>>,
    pub language: String,
    #[serde(default)]
    pub warnings: Vec<String>,
}

impl Meta {
    pub fn load(dir: &Path) -> Option<Meta> {
        serde_json::from_str(&std::fs::read_to_string(dir.join("meta.json")).ok()?).ok()
    }

    pub fn save(&self, dir: &Path) -> Result<(), String> {
        let text = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        std::fs::write(dir.join("meta.json"), text).map_err(|e| e.to_string())
    }

    pub fn local_start(&self) -> LocalDateTime {
        local(self.start)
    }
}

pub fn local(dt: DateTime<Local>) -> LocalDateTime {
    LocalDateTime {
        year: dt.year(),
        month: dt.month(),
        day: dt.day(),
        hour: dt.hour(),
        minute: dt.minute(),
    }
}

pub fn create(language: &str) -> Result<(PathBuf, Meta), String> {
    let now = Local::now();
    let mut dir = crate::paths::sessions_dir().join(now.format("%Y-%m-%d_%H-%M-%S").to_string());
    let mut n = 2;
    while dir.exists() {
        dir = crate::paths::sessions_dir().join(format!("{}_{n}", now.format("%Y-%m-%d_%H-%M-%S")));
        n += 1;
    }
    std::fs::create_dir_all(&dir).map_err(|e| format!("could not create the session folder: {e}"))?;
    let meta = Meta {
        start: now,
        end: None,
        language: language.to_string(),
        warnings: vec![],
    };
    meta.save(&dir)?;
    Ok((dir, meta))
}

/// Sessions left on disk, oldest first, except the one being recorded.
pub fn pending(except: Option<&Path>) -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = std::fs::read_dir(crate::paths::sessions_dir())
        .map(|entries| {
            entries
                .filter_map(|e| e.ok())
                .map(|e| e.path())
                .filter(|p| p.join("meta.json").exists())
                .collect()
        })
        .unwrap_or_default();
    dirs.retain(|d| Some(d.as_path()) != except);
    dirs.sort();
    dirs
}
