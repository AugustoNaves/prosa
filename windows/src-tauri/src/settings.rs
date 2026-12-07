//! Settings saved in %LOCALAPPDATA%\Prosa\settings.json. Keys are never here: they go to the
//! Windows Credential Manager (creds.rs).

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    /// Language spoken in the meetings: pt, en, es, fr, de or it.
    pub language: String,
    /// Who writes the summary: none (default), claude-api, openai, gemini-key, ollama or custom.
    pub provider: String,
    pub claude_model: String,
    pub openai_model: String,
    pub gemini_model: String,
    pub ollama_model: String,
    pub custom_model: String,
    pub custom_base_url: String,
    /// The Claude Code folder of the account to use (empty: %USERPROFILE%\.claude, the default).
    pub claude_config_dir: String,
    /// Model for Gemini through the Antigravity CLI (empty: its default).
    pub gemini_cli_model: String,
    /// Keep the two tracks as WAV next to the minutes (off by default).
    pub keep_audio: bool,
    /// Tell the people in the meeting track apart by voice ([Pessoa 1], [Pessoa 2]…), on by default
    /// like on the Mac. The models (about 33 MB) are downloaded the first time.
    pub separate_voices: bool,
    /// Dictation with a global shortcut (on by default; the shortcut can be changed).
    pub dictation_enabled: bool,
    pub dictation_shortcut: String,
    /// Have the chosen AI clean up the dictated text before it is pasted (off by default).
    pub dictation_clean_up: bool,
    pub onboarding_done: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            language: default_language(),
            provider: "none".into(),
            claude_model: "claude-opus-5-5".into(),
            openai_model: String::new(),
            gemini_model: String::new(),
            ollama_model: String::new(),
            custom_model: String::new(),
            custom_base_url: String::new(),
            claude_config_dir: String::new(),
            gemini_cli_model: String::new(),
            keep_audio: false,
            separate_voices: true,
            dictation_enabled: true,
            dictation_shortcut: prosa_core::dictation::DEFAULT_SHORTCUT.into(),
            dictation_clean_up: false,
            onboarding_done: false,
        }
    }
}

pub const LANGUAGES: [&str; 6] = ["pt", "en", "es", "fr", "de", "it"];

/// The Windows display language when it is one of the six, otherwise Portuguese.
fn default_language() -> String {
    let env = std::env::var("PROSA_LANGUAGE").ok();
    let system = env.or_else(system_language).unwrap_or_default().to_lowercase();
    let base = system.split(['-', '_']).next().unwrap_or("").to_string();
    if LANGUAGES.contains(&base.as_str()) {
        base
    } else {
        "pt".into()
    }
}

#[cfg(windows)]
fn system_language() -> Option<String> {
    use winreg::enums::HKEY_CURRENT_USER;
    let key = winreg::RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey("Control Panel\\International")
        .ok()?;
    key.get_value::<String, _>("LocaleName").ok()
}

#[cfg(not(windows))]
fn system_language() -> Option<String> {
    std::env::var("LANG").ok()
}

impl Settings {
    pub fn load() -> Settings {
        let mut s: Settings = std::fs::read_to_string(crate::paths::settings_file())
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default();
        if !LANGUAGES.contains(&s.language.as_str()) {
            s.language = default_language();
        }
        s
    }

    pub fn save(&self) -> Result<(), String> {
        std::fs::create_dir_all(crate::paths::data_dir()).map_err(|e| e.to_string())?;
        let text = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        let tmp = crate::paths::settings_file().with_extension("json.tmp");
        std::fs::write(&tmp, text).map_err(|e| e.to_string())?;
        std::fs::rename(&tmp, crate::paths::settings_file()).map_err(|e| e.to_string())
    }

    pub fn model_for(&self, provider: &str) -> String {
        match provider {
            "claude-api" | "claude-code" => self.claude_model.clone(),
            "gemini-cli" => self.gemini_cli_model.clone(),
            "openai" => self.openai_model.clone(),
            "gemini-key" => self.gemini_model.clone(),
            "ollama" => self.ollama_model.clone(),
            "custom" => self.custom_model.clone(),
            _ => String::new(),
        }
    }
}
