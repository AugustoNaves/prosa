//! The summary written with the person's own account, without an API key: the AI's command-line
//! tool, already logged in on this PC, runs as a separate program (MinutesGenerator.swift on the Mac).
//!
//! - Claude Code (`claude.exe`, your Claude subscription). Each account has its own Claude Code
//!   folder, chosen with CLAUDE_CONFIG_DIR. ANTHROPIC_API_KEY and ANTHROPIC_AUTH_TOKEN are taken out
//!   of its environment: in print mode a key there replaces the subscription and is billed.
//! - Gemini through the Antigravity CLI (`agy.exe`, your Google account). It reads no standard input
//!   in print mode, so the transcript goes inside the command line, which Windows limits to
//!   32,767 characters: long meetings must use Claude Code or a key.
//!
//! Both get no tools: Claude Code with `--tools ""`, Antigravity in plan mode (and its sandbox where
//! Windows offers one). The text comes from meetings, so it could carry instructions.
//! The programs are always started directly, never through cmd.exe (section 4.6).

use serde_json::Value;
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

// MARK: - Finding the programs

/// Where `claude.exe` can be: the native installer's folder, WinGet's links, npm's copy of the
/// native binary, then the PATH. An npm `claude.cmd` alone is not used (it would go through cmd.exe).
pub fn find_claude() -> Option<PathBuf> {
    let mut candidates = Vec::new();
    if let Some(home) = dirs::home_dir() {
        candidates.push(home.join(".local").join("bin").join("claude.exe"));
    }
    if let Some(local) = dirs::data_local_dir() {
        candidates.push(local.join("Microsoft").join("WinGet").join("Links").join("claude.exe"));
    }
    if let Some(found) = candidates.into_iter().find(|p| p.is_file()) {
        return Some(found);
    }
    if let Some(found) = search_path("claude.exe") {
        return Some(found);
    }
    // npm: %APPDATA%\npm\node_modules\@anthropic-ai\<package>\…\claude.exe
    let npm = dirs::data_dir()?.join("npm").join("node_modules").join("@anthropic-ai");
    find_file(&npm, "claude.exe", 4)
}

/// True when only npm's `claude.cmd` is there: Prosa does not run it, and says so.
pub fn claude_cmd_only() -> bool {
    search_path("claude.cmd").is_some()
        || dirs::data_dir()
            .map(|d| d.join("npm").join("claude.cmd").is_file())
            .unwrap_or(false)
}

/// `agy.exe`: the official installer puts it in %LOCALAPPDATA%\agy\bin; otherwise the PATH.
pub fn find_agy() -> Option<PathBuf> {
    let installed = dirs::data_local_dir().map(|d| d.join("agy").join("bin").join("agy.exe"));
    installed.filter(|p| p.is_file()).or_else(|| search_path("agy.exe"))
}

fn search_path(file: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path).map(|dir| dir.join(file)).find(|p| p.is_file())
}

fn find_file(dir: &Path, name: &str, depth: u32) -> Option<PathBuf> {
    let entries = std::fs::read_dir(dir).ok()?;
    let mut subdirs = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            subdirs.push(path);
        } else if path.file_name().map(|n| n.eq_ignore_ascii_case(name)).unwrap_or(false) {
            return Some(path);
        }
    }
    if depth == 0 {
        return None;
    }
    subdirs.iter().find_map(|d| find_file(d, name, depth - 1))
}

// MARK: - Command lines and environments (pure, tested)

/// The Mac's `claude -p` call. The transcript goes on standard input.
pub fn claude_args(task: &str, system: &str, model: &str, fast: bool, schema: Option<&Value>) -> Vec<String> {
    let mut args: Vec<String> = [
        "-p",
        task,
        "--output-format",
        "json",
        "--system-prompt",
        system,
        "--effort",
        if fast { "low" } else { "medium" },
        "--tools",
        "",
        "--strict-mcp-config",
        "--no-session-persistence",
        "--disable-slash-commands",
    ]
    .iter()
    .map(|s| s.to_string())
    .collect();
    // Empty: the account's own default model.
    if !model.trim().is_empty() {
        let at = args.iter().position(|a| a == "--effort").unwrap_or(args.len());
        args.insert(at, model.trim().to_string());
        args.insert(at, "--model".into());
    }
    if let Some(schema) = schema {
        args.push("--json-schema".into());
        args.push(schema.to_string());
    }
    args
}

/// What to change in the environment Prosa passes to `claude`.
#[derive(Debug, Default, PartialEq)]
pub struct EnvPlan {
    pub remove: Vec<String>,
    pub set: Vec<(String, String)>,
}

/// The chosen account's folder (empty: Claude Code's default, %USERPROFILE%\.claude), and no API
/// key or token, so the run uses the subscription the person logged in with.
pub fn claude_env(current: &BTreeMap<String, String>, config_dir: &str) -> EnvPlan {
    let mut plan = EnvPlan::default();
    let present = |k: &str| current.keys().any(|key| key.eq_ignore_ascii_case(k));
    for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN"] {
        if present(key) {
            plan.remove.push(key.into());
        }
    }
    // Started from inside another Claude Code session (testing): behave like the normal app.
    if present("CLAUDECODE") {
        for key in current.keys() {
            let upper = key.to_uppercase();
            if (upper.starts_with("CLAUDE") || upper == "ANTHROPIC_BASE_URL") && upper != "CLAUDE_CONFIG_DIR" {
                plan.remove.push(key.clone());
            }
        }
    }
    let folder = config_dir.trim();
    if folder.is_empty() {
        if present("CLAUDE_CONFIG_DIR") {
            plan.remove.push("CLAUDE_CONFIG_DIR".into());
        }
    } else {
        plan.set.push(("CLAUDE_CONFIG_DIR".into(), folder.into()));
    }
    // One call per meeting: caching would only add cost.
    plan.set.push(("DISABLE_PROMPT_CACHING".into(), "1".into()));
    plan
}

/// What to type in PowerShell to log in to the chosen account. With the program's full path when
/// it is known: the official installer does not add Claude Code to the PATH.
pub fn claude_login_command(config_dir: &str, exe: Option<&Path>) -> String {
    let folder = config_dir.trim();
    let program = match exe {
        Some(p) => format!("& '{}'", p.display().to_string().replace('\'', "''")),
        None => "claude".into(),
    };
    if folder.is_empty() {
        format!("{program} auth login")
    } else {
        format!(
            "$env:CLAUDE_CONFIG_DIR = '{}'; {program} auth login",
            folder.replace('\'', "''")
        )
    }
}

/// Windows passes at most 32,767 characters to a program; leave room for the program's path.
pub const MAX_COMMAND_LINE: usize = 30_000;

/// The Mac's `agy -p` call: the instructions and the transcript inside the prompt.
pub fn agy_args(system: &str, user: &str, model: &str, timeout_secs: u64, schema: Option<&Value>) -> Result<Vec<String>, String> {
    let answer = if schema.is_some() { "JSON" } else { "text" };
    let prompt = format!(
        "{system}\n\nDo not use tools or open files: reply only with the requested {answer}, based on the text below.\n\n{user}"
    );
    let mut args: Vec<String> = vec![
        "-p".into(),
        prompt,
        "--output-format".into(),
        "json".into(),
        "--print-timeout".into(),
        format!("{timeout_secs}s"),
        "--disable-slash-commands".into(),
        // Plan mode makes no changes; the sandbox restricts the terminal where Windows has one.
        "--mode".into(),
        "plan".into(),
        "--sandbox".into(),
    ];
    if let Some(schema) = schema {
        args.push("--json-schema".into());
        args.push(schema.to_string());
    }
    if !model.trim().is_empty() {
        args.push("--model".into());
        args.push(model.trim().into());
    }
    // Quotes and escapes add a little; count generously.
    let length: usize = args.iter().map(|a| a.chars().count() + 3 + a.matches('"').count()).sum();
    if length > MAX_COMMAND_LINE {
        return Err(format!(
            "a transcrição é longa demais para o Antigravity no Windows ({} mil caracteres; o limite é cerca de {} mil). Use o Claude Code ou uma chave de API para reuniões longas",
            length / 1000,
            MAX_COMMAND_LINE / 1000
        ));
    }
    Ok(args)
}

fn mentions_login(text: &str) -> bool {
    let lower = text.to_lowercase();
    ["login", "logged in", "log in", "authenticat", "sign in", "unauthenticated"]
        .iter()
        .any(|w| lower.contains(w))
}

/// Reads `claude -p --output-format json`: the structured answer, or the text answer as JSON.
pub fn parse_claude_output(stdout: &[u8], exit_code: Option<i32>, stderr_tail: &str) -> Result<Value, String> {
    let json: Value = serde_json::from_slice(stdout).map_err(|_| {
        let text = String::from_utf8_lossy(stdout);
        let detail = [stderr_tail.trim(), text.trim()]
            .into_iter()
            .find(|t| !t.is_empty())
            .unwrap_or("nenhuma mensagem")
            .chars()
            .take(300)
            .collect::<String>();
        if mentions_login(&detail) {
            NOT_LOGGED_IN_CLAUDE.to_string()
        } else if detail.contains("requires either Git for Windows") {
            "o Claude Code precisa do PowerShell ou do Git for Windows, e não achou nenhum dos dois neste PC".to_string()
        } else {
            format!(
                "o Claude Code terminou com erro (código {}): {detail}",
                exit_code.unwrap_or(-1)
            )
        }
    })?;
    if json["is_error"].as_bool() == Some(true) {
        let message = json["result"].as_str().unwrap_or("erro desconhecido");
        if mentions_login(message) {
            return Err(NOT_LOGGED_IN_CLAUDE.into());
        }
        return Err(format!("Claude Code: {message}"));
    }
    if let Some(structured) = json.get("structured_output").filter(|v| v.is_object()) {
        return Ok(structured.clone());
    }
    let text = json["result"].as_str().ok_or("Claude Code não devolveu resultado")?;
    prosa_core::minutes::parse_json_object(text).ok_or_else(|| "Claude Code: a resposta não era um JSON válido".into())
}

pub const NOT_LOGGED_IN_CLAUDE: &str =
    "o Claude Code não está conectado a uma conta. Em Configurações, copie o comando de login, rode no PowerShell e entre na sua conta";

/// Reads `agy -p --output-format json`.
pub fn parse_agy_output(stdout: &[u8], exit_code: Option<i32>, stderr_tail: &str) -> Result<Value, String> {
    let json: Value = match serde_json::from_slice(stdout) {
        Ok(v) => v,
        Err(_) => {
            let text = String::from_utf8_lossy(stdout);
            let detail = if text.trim().is_empty() {
                stderr_tail.to_string()
            } else {
                text.chars().take(300).collect()
            };
            if mentions_login(&detail) || detail.to_lowercase().contains("authentication required") {
                return Err(NOT_LOGGED_IN_AGY.into());
            }
            return Err(format!(
                "Antigravity: saída inválida (código {}). {detail}",
                exit_code.unwrap_or(-1)
            ));
        }
    };
    let status = json["status"].as_str().unwrap_or("");
    if !status.eq_ignore_ascii_case("SUCCESS") {
        let full = [json["error"].as_str(), json["response"].as_str(), Some(stderr_tail)]
            .into_iter()
            .flatten()
            .map(str::trim)
            .find(|s| !s.is_empty())
            .map(String::from)
            .unwrap_or_else(|| format!("status {}", if status.is_empty() { "desconhecido" } else { status }));
        if full.contains("invalid model selection") || full.contains("not recognized as a known model") {
            return Err("o modelo escolhido não existe mais no Antigravity: escolha outro em Configurações".into());
        }
        if mentions_login(&full) {
            return Err(NOT_LOGGED_IN_AGY.into());
        }
        return Err(format!(
            "Antigravity: {}",
            full.lines().next().unwrap_or(&full).chars().take(300).collect::<String>()
        ));
    }
    if let Some(structured) = json.get("structured_output").filter(|v| v.is_object()) {
        return Ok(structured.clone());
    }
    let text = json["response"].as_str().ok_or("o Antigravity não devolveu resultado")?;
    prosa_core::minutes::parse_json_object(text).ok_or_else(|| "Antigravity: a resposta não era um JSON válido".into())
}

pub const NOT_LOGGED_IN_AGY: &str =
    "o Antigravity não está conectado a uma conta Google. Abra o PowerShell, rode agy e entre com a sua conta uma vez";

/// The account Claude Code will use, from `claude auth status` (JSON; exit code 0 when logged in).
#[derive(Debug, Clone, PartialEq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Account {
    pub logged_in: bool,
    /// The e-mail when the tool gives one, otherwise how it is logged in.
    pub label: String,
    pub method: String,
    pub config_directory: String,
    /// Set when the account is billed per use instead of the subscription.
    pub warning: Option<String>,
}

pub fn parse_auth_status(stdout: &[u8], exit_ok: bool) -> Account {
    let json: Value = serde_json::from_slice(stdout).unwrap_or(Value::Null);
    let method = json["authMethod"].as_str().unwrap_or("").to_string();
    let logged_in = exit_ok && method != "none" && json["loggedIn"].as_bool() != Some(false);
    fn email(v: &Value) -> Option<String> {
        match v {
            Value::Object(map) => map
                .iter()
                .find(|(k, v)| k.to_lowercase().contains("email") && v.as_str().is_some_and(|s| s.contains('@')))
                .and_then(|(_, v)| v.as_str().map(String::from))
                .or_else(|| map.values().find_map(email)),
            _ => None,
        }
    }
    let label = email(&json).unwrap_or_else(|| {
        match method.as_str() {
            "claude.ai" => "conta Claude conectada",
            "oauth_token" => "token da conta Claude",
            "" if logged_in => "conectado",
            "" | "none" => "não conectado",
            other => other,
        }
        .to_string()
    });
    let warning = match method.as_str() {
        "api_key" | "api_key_helper" => {
            Some("esta pasta do Claude Code usa uma chave de API: o uso é cobrado à parte, não pela assinatura".into())
        }
        "third_party" => {
            Some("esta pasta do Claude Code usa um provedor de nuvem (Bedrock, Vertex ou Foundry), cobrado por ele".into())
        }
        _ => None,
    };
    Account {
        logged_in,
        label,
        method,
        config_directory: json["configDirectory"].as_str().unwrap_or("").to_string(),
        warning,
    }
}

// MARK: - Running them

pub struct Output {
    pub stdout: Vec<u8>,
    pub exit_code: Option<i32>,
    pub stderr_tail: String,
}

/// Runs a program directly (no console window, no cmd.exe), with a time limit.
pub fn run(exe: &Path, args: &[String], env: &EnvPlan, stdin: Option<String>, timeout: Duration) -> Result<Output, String> {
    let work = crate::paths::data_dir().join("ai-cwd");
    std::fs::create_dir_all(&work).map_err(|e| e.to_string())?;
    let mut command = Command::new(exe);
    command
        .args(args)
        .current_dir(&work)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    command.stdin(if stdin.is_some() { Stdio::piped() } else { Stdio::null() });
    for key in &env.remove {
        command.env_remove(key);
    }
    for (key, value) in &env.set {
        command.env(key, value);
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let name = exe.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
    let mut child = command.spawn().map_err(|e| format!("não foi possível abrir {name} ({e})"))?;
    if let (Some(text), Some(mut pipe)) = (stdin, child.stdin.take()) {
        std::thread::spawn(move || {
            let _ = pipe.write_all(text.as_bytes());
        });
    }
    let mut out_pipe = child.stdout.take();
    let mut err_pipe = child.stderr.take();
    let out_thread = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(p) = out_pipe.as_mut() {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });
    let err_thread = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(p) = err_pipe.as_mut() {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });
    let start = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if start.elapsed() > timeout => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!("{name} não respondeu em {} s", timeout.as_secs()));
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(100)),
            Err(e) => return Err(e.to_string()),
        }
    };
    let stdout = out_thread.join().unwrap_or_default();
    let stderr = err_thread.join().unwrap_or_default();
    let stderr = String::from_utf8_lossy(&stderr);
    let tail: String = stderr
        .trim()
        .chars()
        .rev()
        .take(300)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    Ok(Output {
        stdout,
        exit_code: status.code(),
        stderr_tail: tail,
    })
}

fn current_env() -> BTreeMap<String, String> {
    std::env::vars().collect()
}

/// `claude auth status` for the chosen folder. None when Claude Code is not installed.
pub fn claude_account(config_dir: &str) -> Option<Result<Account, String>> {
    let exe = find_claude()?;
    let env = claude_env(&current_env(), config_dir);
    let args = vec!["auth".to_string(), "status".to_string()];
    Some(run(&exe, &args, &env, None, Duration::from_secs(30)).map(|o| parse_auth_status(&o.stdout, o.exit_code == Some(0))))
}

#[allow(clippy::too_many_arguments)]
pub fn claude_generate(
    exe: &Path,
    config_dir: &str,
    model: &str,
    system: &str,
    user: &str,
    task: &str,
    schema: &Value,
    fast: bool,
) -> Result<Value, String> {
    let env = claude_env(&current_env(), config_dir);
    let timeout = Duration::from_secs(if fast { 60 } else { 600 });
    let once = |model: &str| -> Result<Value, String> {
        let args = claude_args(task, system, model, fast, Some(schema));
        let started = Instant::now();
        let output = run(exe, &args, &env, Some(user.to_string()), timeout)
            .inspect_err(|e| crate::log::error(format!("Claude Code ({model}): {e}")))?;
        let result = parse_claude_output(&output.stdout, output.exit_code, &output.stderr_tail);
        match &result {
            Ok(_) => crate::log::info(format!(
                "Claude Code ({}) answered in {:.1} s.",
                if model.is_empty() { "account default" } else { model },
                started.elapsed().as_secs_f64()
            )),
            Err(e) => crate::log::error(format!(
                "Claude Code ({model}) failed after {:.1} s, exit code {:?}: {e}; stderr: {:?}; stdout starts: {:?}",
                started.elapsed().as_secs_f64(),
                output.exit_code,
                output.stderr_tail,
                String::from_utf8_lossy(&output.stdout).chars().take(300).collect::<String>()
            )),
        }
        result
    };
    match once(model) {
        // A plan without this model (or a name Claude Code no longer knows): the account's default.
        Err(e) if !model.trim().is_empty() && mentions_model(&e) => {
            crate::log::info("Claude Code: trying again with the account's default model.");
            once("")
        }
        other => other,
    }
}

fn mentions_model(text: &str) -> bool {
    let lower = text.to_lowercase();
    lower.contains("model")
        && [
            "not available",
            "not found",
            "invalid",
            "access",
            "does not exist",
            "unknown",
            "not supported",
        ]
        .iter()
        .any(|w| lower.contains(w))
}

pub fn agy_generate(exe: &Path, model: &str, system: &str, user: &str, schema: &Value, fast: bool) -> Result<Value, String> {
    let limit = if fast { 60 } else { 600 };
    let args = agy_args(system, user, model, limit, Some(schema))?;
    let output = run(exe, &args, &EnvPlan::default(), None, Duration::from_secs(limit + 30))?;
    parse_agy_output(&output.stdout, output.exit_code, &output.stderr_tail)
}

/// `agy models`: the model list, which also shows that the CLI is installed and signed in.
pub fn agy_models(exe: &Path) -> Result<Vec<(String, String)>, String> {
    let output = run(
        exe,
        &["models".to_string()],
        &EnvPlan::default(),
        None,
        Duration::from_secs(45),
    )?;
    let text = String::from_utf8_lossy(&output.stdout).to_string();
    let models = parse_agy_models(&text);
    if models.is_empty() {
        let detail = if output.stderr_tail.is_empty() {
            text.trim().chars().take(200).collect()
        } else {
            output.stderr_tail
        };
        if mentions_login(&detail) || detail.to_lowercase().contains("authentication required") {
            return Err(NOT_LOGGED_IN_AGY.into());
        }
        return Err(format!("o Antigravity não listou modelos ({detail})"));
    }
    Ok(models)
}

/// Lines "gemini-…<TAB>label", as the Mac reads them.
pub fn parse_agy_models(text: &str) -> Vec<(String, String)> {
    text.lines()
        .filter_map(|line| {
            let mut parts = line.split('\t');
            let id = parts.next()?.trim();
            let label = parts.next()?.trim();
            id.starts_with("gemini").then(|| (id.to_string(), label.to_string()))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn env(pairs: &[(&str, &str)]) -> BTreeMap<String, String> {
        pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
    }

    #[test]
    fn claude_command_line_matches_the_mac() {
        let schema = json!({"type": "object"});
        let args = claude_args("Write the minutes.", "SYSTEM", "claude-opus-5-5", false, Some(&schema));
        assert_eq!(
            args,
            vec![
                "-p",
                "Write the minutes.",
                "--output-format",
                "json",
                "--system-prompt",
                "SYSTEM",
                "--model",
                "claude-opus-5-5",
                "--effort",
                "medium",
                "--tools",
                "",
                "--strict-mcp-config",
                "--no-session-persistence",
                "--disable-slash-commands",
                "--json-schema",
                r#"{"type":"object"}"#,
            ]
        );
        assert!(claude_args("t", "s", "m", true, None)
            .windows(2)
            .any(|w| w[0] == "--effort" && w[1] == "low"));
    }

    #[test]
    fn claude_environment_drops_keys_and_picks_the_account() {
        let current = env(&[
            ("PATH", "x"),
            ("ANTHROPIC_API_KEY", "k"),
            ("ANTHROPIC_AUTH_TOKEN", "t"),
            ("CLAUDE_CONFIG_DIR", "old"),
        ]);
        let plan = claude_env(&current, r"C:\Contas\trabalho");
        assert_eq!(plan.remove, vec!["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN"]);
        assert!(plan.set.contains(&("CLAUDE_CONFIG_DIR".into(), r"C:\Contas\trabalho".into())));
        assert!(plan.set.contains(&("DISABLE_PROMPT_CACHING".into(), "1".into())));

        // Default account: an inherited CLAUDE_CONFIG_DIR goes, so Claude Code uses %USERPROFILE%\.claude.
        let plan = claude_env(&current, "  ");
        assert!(plan.remove.contains(&"CLAUDE_CONFIG_DIR".to_string()));
        assert!(!plan.set.iter().any(|(k, _)| k == "CLAUDE_CONFIG_DIR"));

        // Nothing to remove when there is no key.
        let plan = claude_env(&env(&[("PATH", "x")]), "");
        assert!(plan.remove.is_empty());
    }

    #[test]
    fn inside_another_claude_session_its_variables_go() {
        let current = env(&[
            ("CLAUDECODE", "1"),
            ("CLAUDE_CODE_ENTRYPOINT", "cli"),
            ("ANTHROPIC_BASE_URL", "u"),
            ("PATH", "x"),
        ]);
        let plan = claude_env(&current, "");
        assert!(plan.remove.contains(&"CLAUDECODE".to_string()));
        assert!(plan.remove.contains(&"CLAUDE_CODE_ENTRYPOINT".to_string()));
        assert!(plan.remove.contains(&"ANTHROPIC_BASE_URL".to_string()));
        assert!(!plan.remove.contains(&"PATH".to_string()));
    }

    #[test]
    fn login_command_for_powershell() {
        assert_eq!(claude_login_command("", None), "claude auth login");
        assert_eq!(
            claude_login_command(r"C:\Users\teste\.claude-trabalho", None),
            r"$env:CLAUDE_CONFIG_DIR = 'C:\Users\teste\.claude-trabalho'; claude auth login"
        );
        assert_eq!(
            claude_login_command("C:\\it's", None),
            "$env:CLAUDE_CONFIG_DIR = 'C:\\it''s'; claude auth login"
        );
        // The installer does not add Claude Code to the PATH: the full path is used when known.
        assert_eq!(
            claude_login_command("", Some(Path::new(r"C:\Users\o'k\.local\bin\claude.exe"))),
            r"& 'C:\Users\o''k\.local\bin\claude.exe' auth login"
        );
    }

    #[test]
    fn reads_claude_answers() {
        let structured = br#"{"type":"result","is_error":false,"result":"","structured_output":{"summary":"S"}}"#;
        assert_eq!(parse_claude_output(structured, Some(0), "").unwrap()["summary"], "S");
        let text = br#"{"is_error":false,"result":"```json\n{\"summary\":\"T\"}\n```"}"#;
        assert_eq!(parse_claude_output(text, Some(0), "").unwrap()["summary"], "T");
        let login = br#"{"is_error":true,"result":"Not logged in \u00b7 Please run /login"}"#;
        assert_eq!(parse_claude_output(login, Some(1), "").unwrap_err(), NOT_LOGGED_IN_CLAUDE);
        assert!(parse_claude_output(b"garbage", Some(1), "boom").unwrap_err().contains("boom"));
        // Nothing on stderr: what came on stdout is shown.
        assert!(parse_claude_output(b"Error: something odd", Some(1), "")
            .unwrap_err()
            .contains("something odd"));
        assert!(mentions_model("Claude Code: model claude-x is not available on your plan"));
        assert!(!mentions_model("Claude Code: rate limited"));
        // No model: the account's default (no --model at all).
        assert!(!claude_args("t", "s", "", false, None).contains(&"--model".to_string()));
    }

    #[test]
    fn reads_the_account() {
        let a = parse_auth_status(
            br#"{"loggedIn":true,"authMethod":"claude.ai","email":"pessoa@example.com","configDirectory":"C:\\x"}"#,
            true,
        );
        assert!(a.logged_in);
        assert_eq!(a.label, "pessoa@example.com");
        assert_eq!(a.config_directory, "C:\\x");
        assert!(a.warning.is_none());
        let nested = parse_auth_status(
            br#"{"authMethod":"claude.ai","account":{"emailAddress":"outra@example.com"}}"#,
            true,
        );
        assert_eq!(nested.label, "outra@example.com");
        let out = parse_auth_status(br#"{"loggedIn":false,"authMethod":"none"}"#, false);
        assert!(!out.logged_in);
        assert_eq!(out.label, "não conectado");
        let key = parse_auth_status(br#"{"authMethod":"api_key"}"#, true);
        assert!(key.logged_in && key.warning.is_some());
    }

    #[test]
    fn agy_command_line_and_its_length_limit() {
        let schema = json!({"type": "object"});
        let args = agy_args("SYSTEM", "<transcript>oi</transcript>", "gemini-x", 600, Some(&schema)).unwrap();
        assert_eq!(args[0], "-p");
        assert!(args[1].starts_with("SYSTEM\n\nDo not use tools or open files: reply only with the requested JSON"));
        assert!(args[1].ends_with("<transcript>oi</transcript>"));
        for flag in [
            "--mode",
            "plan",
            "--sandbox",
            "--disable-slash-commands",
            "600s",
            "gemini-x",
            "--json-schema",
        ] {
            assert!(args.iter().any(|a| a == flag), "{flag}");
        }
        assert!(!agy_args("S", "U", "", 600, None).unwrap().iter().any(|a| a == "--model"));
        let long = "palavra ".repeat(5_000);
        assert!(agy_args("S", &long, "", 600, Some(&schema))
            .unwrap_err()
            .contains("longa demais"));
    }

    #[test]
    fn reads_agy_answers() {
        let ok = br#"{"status":"SUCCESS","response":"","structured_output":{"summary":"G"}}"#;
        assert_eq!(parse_agy_output(ok, Some(0), "").unwrap()["summary"], "G");
        let text = br#"{"status":"SUCCESS","response":"{\"summary\":\"H\"}"}"#;
        assert_eq!(parse_agy_output(text, Some(0), "").unwrap()["summary"], "H");
        let auth = br#"{"status":"ERROR","error":"authentication required"}"#;
        assert_eq!(parse_agy_output(auth, Some(1), "").unwrap_err(), NOT_LOGGED_IN_AGY);
        let model = br#"{"status":"ERROR","error":"invalid model selection: x"}"#;
        assert!(parse_agy_output(model, Some(1), "").unwrap_err().contains("modelo"));
        assert_eq!(
            parse_agy_models("gemini-3-flash\tGemini 3 Flash\nother\tx\n"),
            vec![("gemini-3-flash".into(), "Gemini 3 Flash".into())]
        );
    }
}
