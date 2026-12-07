//! The summary by AI, with the person's own key (MinutesGenerator.swift and AIServices.swift).
//! Only the transcript text leaves the PC, never the audio. "No AI" is the default.
//!
//! - Claude API: the Mac's request, as is (structured output with the minutes schema).
//! - OpenAI, Gemini (AI Studio key), Ollama and any other OpenAI-compatible service: one client,
//!   asking first for strict JSON, then plain JSON, then text.

use prosa_core::minutes::{self, Minutes};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::time::Duration;

pub struct Provider {
    pub id: &'static str,
    pub title: &'static str,
    pub base_url: Option<&'static str>,
    pub needs_key: bool,
}

pub const PROVIDERS: [Provider; 8] = [
    Provider {
        id: "none",
        title: "Sem IA (só a transcrição)",
        base_url: None,
        needs_key: false,
    },
    // With the person's own account, through the command-line tool already logged in (cli_ai.rs).
    Provider {
        id: "claude-code",
        title: "Claude Code (sua conta Claude, sem chave)",
        base_url: None,
        needs_key: false,
    },
    Provider {
        id: "gemini-cli",
        title: "Gemini pelo Antigravity (sua conta Google, sem chave)",
        base_url: None,
        needs_key: false,
    },
    Provider {
        id: "claude-api",
        title: "Claude API (sua chave)",
        base_url: Some("https://api.anthropic.com/v1"),
        needs_key: true,
    },
    Provider {
        id: "openai",
        title: "OpenAI (sua chave)",
        base_url: Some("https://api.openai.com/v1"),
        needs_key: true,
    },
    Provider {
        id: "gemini-key",
        title: "Gemini (chave do Google AI Studio)",
        base_url: Some("https://generativelanguage.googleapis.com/v1beta/openai"),
        needs_key: true,
    },
    Provider {
        id: "ollama",
        title: "Ollama (neste PC, sem internet)",
        base_url: Some("http://localhost:11434/v1"),
        needs_key: false,
    },
    Provider {
        id: "custom",
        title: "Outro serviço compatível com OpenAI",
        base_url: None,
        needs_key: false,
    },
];

pub fn provider(id: &str) -> Option<&'static Provider> {
    PROVIDERS.iter().find(|p| p.id == id)
}

pub fn agent(read_timeout: Duration) -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(20))
        .timeout_read(read_timeout)
        .try_proxy_from_env(true)
        .user_agent(concat!("Prosa-Windows/", env!("CARGO_PKG_VERSION")))
        .build()
}

/// Keys may only travel encrypted (https), except to services on this PC (Ollama, LM Studio).
pub fn is_safe_address(url: &str) -> bool {
    let lower = url.to_lowercase();
    if lower.starts_with("https://") {
        return true;
    }
    let Some(rest) = lower.strip_prefix("http://") else {
        return false;
    };
    let host = rest.split(['/', '?']).next().unwrap_or("");
    let host = if host.starts_with('[') {
        host.split(']').next().map(|h| format!("{h}]")).unwrap_or_default()
    } else {
        host.split(':').next().unwrap_or("").to_string()
    };
    matches!(host.as_str(), "localhost" | "127.0.0.1" | "[::1]")
}

pub struct Connection {
    pub provider: &'static Provider,
    pub base_url: String,
    pub key: Option<String>,
    pub model: String,
}

impl Connection {
    pub fn label(&self) -> String {
        format!("{} · {}", self.provider.title, self.model)
    }
}

/// Who writes the summary.
pub enum Engine {
    /// An API with a key, or a local OpenAI-compatible service.
    Http(Connection),
    /// Claude Code with the person's Claude account (the folder empty: the default account).
    ClaudeCode {
        exe: PathBuf,
        config_dir: String,
        model: String,
    },
    /// The Antigravity CLI with the person's Google account (model empty: its default).
    Antigravity { exe: PathBuf, model: String },
}

impl Engine {
    pub fn label(&self) -> String {
        match self {
            Engine::Http(c) => c.label(),
            Engine::ClaudeCode { model, .. } => format!(
                "Claude Code (your account) · {}",
                if model.is_empty() { "account default" } else { model }
            ),
            Engine::Antigravity { model, .. } => {
                format!(
                    "Gemini via Antigravity (your account) · {}",
                    if model.is_empty() { "default model" } else { model }
                )
            }
        }
    }
}

/// The engine for the chosen provider, or why it is not ready. None for "no AI".
pub fn connection(settings: &crate::settings::Settings) -> Result<Option<Engine>, String> {
    let Some(p) = provider(&settings.provider) else {
        return Ok(None);
    };
    match p.id {
        "none" => return Ok(None),
        "claude-code" => {
            let Some(exe) = crate::cli_ai::find_claude() else {
                return Err(if crate::cli_ai::claude_cmd_only() {
                    CLAUDE_NPM_ONLY.into()
                } else {
                    CLAUDE_MISSING.into()
                });
            };
            // Empty: the account's own default model (no --model).
            let model = settings.claude_model.trim().to_string();
            return Ok(Some(Engine::ClaudeCode {
                exe,
                config_dir: settings.claude_config_dir.trim().into(),
                model,
            }));
        }
        "gemini-cli" => {
            let exe = crate::cli_ai::find_agy().ok_or(AGY_MISSING)?;
            return Ok(Some(Engine::Antigravity {
                exe,
                model: settings.gemini_cli_model.trim().into(),
            }));
        }
        _ => {}
    }
    let base_url = match p.base_url {
        Some(u) => u.to_string(),
        None => settings.custom_base_url.trim().trim_end_matches('/').to_string(),
    };
    if base_url.is_empty() {
        return Err("the service address is empty".into());
    }
    if !is_safe_address(&base_url) {
        return Err(INSECURE.into());
    }
    let key = crate::creds::read_key(p.id);
    if p.needs_key && key.is_none() {
        return Err(format!("{}: no key saved", p.title));
    }
    let model = settings.model_for(p.id).trim().to_string();
    if model.is_empty() {
        return Err(format!("{}: no model chosen", p.title));
    }
    Ok(Some(Engine::Http(Connection {
        provider: p,
        base_url,
        key,
        model,
    })))
}

pub const CLAUDE_MISSING: &str = "o Claude Code não está instalado neste PC. Instale pelo PowerShell com: irm https://claude.ai/install.ps1 | iex — depois entre na sua conta";
pub const CLAUDE_NPM_ONLY: &str = "o Claude Code foi instalado pelo npm e o Prosa não achou o claude.exe. Instale pelo instalador oficial (no PowerShell: irm https://claude.ai/install.ps1 | iex)";
pub const AGY_MISSING: &str = "o Antigravity CLI não está instalado neste PC. Instale pelo PowerShell com: irm https://antigravity.google/cli/install.ps1 | iex — depois rode agy e entre com a sua conta Google";

pub const INSECURE: &str = "the address must start with https:// (http:// only for services on this PC, like Ollama), so the key and the text travel encrypted";

/// One structured request to whoever answers: the parsed JSON object of the answer.
fn ask_json(engine: &Engine, system: &str, user: &str, task: &str, schema: &Value, fast: bool) -> Result<Value, String> {
    let conn = match engine {
        Engine::Http(conn) => conn,
        Engine::ClaudeCode { exe, config_dir, model } => {
            return crate::cli_ai::claude_generate(exe, config_dir, model, system, user, task, schema, fast);
        }
        Engine::Antigravity { exe, model } => {
            return crate::cli_ai::agy_generate(exe, model, system, user, schema, fast);
        }
    };
    let text = if conn.provider.id == "claude-api" {
        claude(conn, system, user, schema)?
    } else {
        compatible(conn, system, &format!("{task}\n\n{user}"), schema)?
    };
    minutes::parse_json_object(&text).ok_or_else(|| "the answer was not valid JSON".into())
}

pub fn generate(
    engine: &Engine,
    transcript: &str,
    context: &str,
    strings: &prosa_core::strings::MinutesStrings,
    glossary: &[String],
) -> Result<Minutes, String> {
    let system = minutes::system_prompt(strings, glossary);
    let user = minutes::user_text(context, transcript);
    let value = ask_json(engine, &system, &user, minutes::TASK, &minutes::schema(), false)?;
    minutes::decode(value).ok_or_else(|| "the minutes JSON was not in the expected format".into())
}

/// The dictation clean-up (MinutesGenerator.cleanUpDictation on the Mac): the corrected text.
pub fn clean_up_dictation(engine: &Engine, text: &str, language_name: &str, glossary: &[String]) -> Result<String, String> {
    use prosa_core::dictation as d;
    let system = d::clean_up_system_prompt(language_name, glossary);
    let value = ask_json(
        engine,
        &system,
        &d::clean_up_user_text(text),
        d::CLEAN_UP_TASK,
        &d::clean_up_schema(),
        true,
    )?;
    let answer = value
        .get("text")
        .and_then(Value::as_str)
        .ok_or("the clean-up returned no text")?;
    d::checked_clean_up(text, answer)
}

fn error_message(body: &str) -> Option<String> {
    let v: Value = serde_json::from_str(body).ok()?;
    let e = v.get("error")?;
    e.get("message")
        .and_then(|m| m.as_str())
        .map(String::from)
        .or_else(|| e.as_str().map(String::from))
}

fn claude(conn: &Connection, system: &str, user: &str, schema: &Value) -> Result<String, String> {
    let key = conn.key.clone().unwrap_or_default();
    let use_fallbacks = !conn.model.contains("haiku");
    let mut body = json!({
        "model": conn.model,
        "max_tokens": 16000,
        "system": system,
        "messages": [{"role": "user", "content": user}],
        "output_config": {"effort": "medium", "format": {"type": "json_schema", "schema": schema}},
    });
    if use_fallbacks {
        body["fallbacks"] = json!("default");
    }
    let agent = agent(Duration::from_secs(600));
    let mut last = String::from("no response");
    for attempt in 0..3u64 {
        if attempt > 0 {
            std::thread::sleep(Duration::from_secs(attempt * attempt * 3));
        }
        let mut request = agent
            .post(&format!("{}/messages", conn.base_url))
            .set("content-type", "application/json")
            .set("x-api-key", &key)
            .set("anthropic-version", "2026-10-21");
        if use_fallbacks {
            request = request.set("anthropic-beta", "server-side-fallback-2026-07-01");
        }
        match request.send_json(body.clone()) {
            Ok(response) => {
                let json: Value = response.into_json().map_err(|_| "unreadable JSON".to_string())?;
                match json["stop_reason"].as_str() {
                    Some("refusal") => return Err("Claude API: the model declined this request".into()),
                    Some("max_tokens") => return Err("Claude API: the response was cut off for length".into()),
                    _ => {}
                }
                let text = json["content"].as_array().and_then(|blocks| {
                    blocks
                        .iter()
                        .find(|b| b["type"] == "text")
                        .and_then(|b| b["text"].as_str())
                        .map(String::from)
                });
                return text.ok_or_else(|| "Claude API: no text block".into());
            }
            Err(ureq::Error::Status(status, response)) => {
                let body = response.into_string().unwrap_or_default();
                last = format!("Claude API: {}", error_message(&body).unwrap_or(format!("HTTP {status}")));
                if status == 429 || status >= 500 {
                    continue;
                }
                if status == 401 || status == 403 {
                    return Err(format!("{last} (check the key in Settings)"));
                }
                return Err(last);
            }
            Err(e) => last = format!("Claude API: connection failed ({e})"),
        }
    }
    Err(last)
}

fn compatible(conn: &Connection, system: &str, user: &str, schema: &Value) -> Result<String, String> {
    let title = conn.provider.title;
    let timeout = if conn.provider.id == "ollama" { 900 } else { 600 };
    let agent = agent(Duration::from_secs(timeout));
    let mut last = format!("{title}: no answer");
    for mode in ["json_schema", "json_object", "text"] {
        let mut system_text = system.to_string();
        if mode != "json_schema" {
            system_text +=
                &format!("\n\nReply only with one JSON object that follows this JSON Schema, with no other text:\n{schema}");
        }
        let mut body = json!({
            "model": conn.model,
            "messages": [{"role": "system", "content": system_text}, {"role": "user", "content": user}],
        });
        match mode {
            "json_schema" => {
                body["response_format"] =
                    json!({"type": "json_schema", "json_schema": {"name": "answer", "strict": true, "schema": schema}})
            }
            "json_object" => body["response_format"] = json!({"type": "json_object"}),
            _ => {}
        }
        let mut request = agent
            .post(&format!("{}/chat/completions", conn.base_url))
            .set("Content-Type", "application/json");
        if let Some(key) = &conn.key {
            request = request.set("Authorization", &format!("Bearer {key}"));
        }
        match request.send_json(body) {
            Ok(response) => {
                let json: Value = response.into_json().map_err(|_| format!("{title}: unreadable JSON"))?;
                let message = &json["choices"][0]["message"];
                if let Some(refusal) = message["refusal"].as_str().filter(|r| !r.is_empty()) {
                    return Err(format!("{title}: the model declined ({refusal})"));
                }
                let content = message["content"].as_str().unwrap_or("").trim().to_string();
                if content.is_empty() {
                    return Err(format!("{title}: the answer was empty"));
                }
                return Ok(content);
            }
            Err(ureq::Error::Status(status, response)) => {
                let detail = error_message(&response.into_string().unwrap_or_default()).unwrap_or(format!("HTTP {status}"));
                last = format!("{title}: {detail}");
                // The service did not accept this response format: try the next, simpler one.
                if (status == 400 || status == 422) && mode != "text" {
                    continue;
                }
                return Err(match status {
                    401 | 403 => format!("{title} rejected the key ({detail})"),
                    404 => format!("{title} does not know the model {} ({detail})", conn.model),
                    429 => format!("{title} says the usage limit was reached ({detail})"),
                    _ => last,
                });
            }
            Err(e) => {
                return Err(if conn.provider.id == "ollama" {
                    "Ollama is not running: open Ollama on this PC and try again".into()
                } else {
                    format!("{title}: could not connect ({e})")
                })
            }
        }
    }
    Err(last)
}

/// Checks the connection by listing the models (sends no text). Returns the model ids.
pub fn list_models(provider_id: &str, base_url: &str, key: Option<&str>) -> Result<Vec<String>, String> {
    if !is_safe_address(base_url) {
        return Err(INSECURE.into());
    }
    let agent = agent(Duration::from_secs(20));
    let mut request = agent.get(&format!("{}/models", base_url.trim_end_matches('/')));
    if let Some(key) = key {
        request = if provider_id == "claude-api" {
            request.set("x-api-key", key).set("anthropic-version", "2026-10-21")
        } else {
            request.set("Authorization", &format!("Bearer {key}"))
        };
    }
    let response = request.call().map_err(|e| match e {
        ureq::Error::Status(status, r) => {
            let detail = error_message(&r.into_string().unwrap_or_default()).unwrap_or(format!("HTTP {status}"));
            if status == 401 || status == 403 {
                format!("the key was rejected ({detail})")
            } else {
                detail
            }
        }
        other => format!("could not connect ({other})"),
    })?;
    let json: Value = response.into_json().map_err(|e| e.to_string())?;
    let mut ids: Vec<String> = json["data"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|m| m["id"].as_str())
                .map(|s| s.trim_start_matches("models/").to_string())
                .collect()
        })
        .unwrap_or_default();
    ids.sort();
    ids.dedup();
    Ok(ids)
}

/// The model to suggest first: a quick, inexpensive one, which is plenty for minutes.
pub fn suggested_model(provider_id: &str, models: &[String]) -> Option<String> {
    let preferences: &[&str] = match provider_id {
        "claude-api" => &["claude-opus-5-5", "opus", "sonnet"],
        "openai" => &["gpt-5-mini", "mini", "gpt-5", "gpt-4.1"],
        "gemini-key" => &["flash", "pro"],
        _ => &[],
    };
    let usable = |m: &&String| !m.contains("embed") && !m.contains("audio") && !m.contains("image");
    for p in preferences {
        if let Some(m) = models.iter().filter(usable).find(|m| m.contains(p)) {
            return Some(m.clone());
        }
    }
    models.iter().find(|m| !m.contains("embed")).cloned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_encrypted_or_local() {
        assert!(is_safe_address("https://api.openai.com/v1"));
        assert!(is_safe_address("http://localhost:11434/v1"));
        assert!(is_safe_address("http://127.0.0.1:1234/v1"));
        assert!(!is_safe_address("http://example.com/v1"));
        assert!(!is_safe_address("http://localhost.example.com/v1"));
    }
}
