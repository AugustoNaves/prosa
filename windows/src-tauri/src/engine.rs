//! Speech to text with whisper.cpp (section 5 of the specification), run as a separate program
//! (whisper-cli.exe, installed next to Prosa.exe): if it crashes, Prosa keeps the recording.
//!
//! Meeting configuration measured on the Mac (section 5.2): `-mc 0` (no text carried from one
//! window to the next), timestamps on (no `-nt`), no `-sns`; the "[Música]" marks are filtered
//! in the text afterwards (prosa_core::whisper).

use prosa_core::transcript::Phrase;
use sha2::{Digest, Sha256};
use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

pub struct Model {
    pub file: &'static str,
    pub url: &'static str,
    pub sha256: &'static str,
    pub approx_mb: u32,
}

/// The fixed address and SHA-256 of the speech model (especificacoes/etapa-0/LEIA-ME.md).
pub const MODEL: Model = Model {
    file: "ggml-small-q5_1.bin",
    url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
    sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb",
    approx_mb: 190,
};

pub fn model_path() -> PathBuf {
    crate::paths::models_dir().join(MODEL.file)
}

/// The model is only saved under its final name after its SHA-256 matched.
pub fn model_ready() -> bool {
    std::fs::metadata(model_path())
        .map(|m| m.len() > 100_000_000)
        .unwrap_or(false)
}

/// Downloads the model to a temporary file, checks its SHA-256 and only then gives it its name.
pub fn download_model(progress: impl Fn(u64, u64)) -> Result<(), String> {
    std::fs::create_dir_all(crate::paths::models_dir()).map_err(|e| e.to_string())?;
    let part = model_path().with_extension("part");
    crate::log::info(format!("Downloading the speech model from {}.", MODEL.url));
    let agent = crate::ai::agent(Duration::from_secs(60));
    let response = agent.get(MODEL.url).call().map_err(|e| format!("download failed: {e}"))?;
    let total: u64 = response.header("Content-Length").and_then(|v| v.parse().ok()).unwrap_or(0);
    let mut reader = response.into_reader();
    let mut file = std::fs::File::create(&part).map_err(|e| e.to_string())?;
    let mut hasher = Sha256::new();
    let mut buffer = vec![0u8; 256 * 1024];
    let mut done = 0u64;
    let mut last = Instant::now();
    loop {
        let n = reader.read(&mut buffer).map_err(|e| format!("download interrupted: {e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buffer[..n]);
        file.write_all(&buffer[..n]).map_err(|e| e.to_string())?;
        done += n as u64;
        if last.elapsed() >= Duration::from_millis(250) {
            progress(done, total);
            last = Instant::now();
        }
    }
    file.flush().map_err(|e| e.to_string())?;
    drop(file);
    progress(done, total);
    let digest: String = hasher.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if digest != MODEL.sha256 {
        let _ = std::fs::remove_file(&part);
        crate::log::error(format!("Model SHA-256 mismatch ({done} bytes): got {digest}."));
        return Err("the downloaded file did not match the expected SHA-256, so it was deleted. Try again.".into());
    }
    std::fs::rename(&part, model_path()).map_err(|e| e.to_string())?;
    crate::log::info(format!("Speech model ready ({done} bytes, SHA-256 checked)."));
    Ok(())
}

/// When to give up on a transcription: a time limit (default: 6× the audio plus 10 minutes) and a
/// flag the person can raise to cancel it.
#[derive(Default, Clone)]
pub struct Stop {
    pub limit: Option<Duration>,
    pub cancel: Option<std::sync::Arc<std::sync::atomic::AtomicBool>>,
}

pub const CANCELLED: &str = "cancelado";

pub struct Transcribed {
    pub phrase: Phrase,
    pub seconds: f64,
}

/// Transcribes one 16 kHz WAV. `relative_wav` is relative to %LOCALAPPDATA%\Prosa: whisper-cli
/// reads its arguments as ANSI text, so absolute paths with accents (C:\Users\João) would break.
pub fn transcribe(
    relative_wav: &str,
    language: &str,
    audio_seconds: f64,
    threads: usize,
    stop: &Stop,
    progress: impl Fn(u32),
) -> Result<Transcribed, String> {
    let cli = crate::paths::helper("whisper-cli");
    if !cli.exists() {
        return Err(format!("whisper-cli was not found next to Prosa ({})", cli.display()));
    }
    let data = crate::paths::data_dir();
    let out_base = relative_wav.trim_end_matches(".wav").to_string();
    let json_path = data.join(format!("{out_base}.json"));
    let _ = std::fs::remove_file(&json_path);
    let model = format!("models/{}", MODEL.file);
    let args: Vec<String> = [
        "-m",
        &model,
        "-f",
        relative_wav,
        "-l",
        language,
        "-t",
        &threads.to_string(),
        "-mc",
        "0",
        "-ml",
        "1",
        "-sow",
        "-oj",
        "-of",
        &out_base,
        "-pp",
    ]
    .iter()
    .map(|s| s.to_string())
    .collect();
    crate::log::info(format!("whisper-cli {} ({audio_seconds:.0} s of audio).", args.join(" ")));

    let mut command = Command::new(&cli);
    command
        .current_dir(&data)
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        command.creation_flags(CREATE_NO_WINDOW);
    }
    let started = Instant::now();
    let mut child = command.spawn().map_err(|e| format!("could not start whisper-cli: {e}"))?;

    let limit = stop
        .limit
        .unwrap_or_else(|| Duration::from_secs_f64(audio_seconds * 6.0 + 600.0));
    let pid = child.id();
    let watchdog_done = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let timed_out = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    {
        let done = watchdog_done.clone();
        let timed_out = timed_out.clone();
        let cancel = stop.cancel.clone();
        std::thread::spawn(move || {
            let start = Instant::now();
            while !done.load(std::sync::atomic::Ordering::Relaxed) {
                if cancel.as_ref().is_some_and(|c| c.load(std::sync::atomic::Ordering::Relaxed)) {
                    crate::log::info("whisper-cli: cancelled, stopping it.");
                    kill(pid);
                    break;
                }
                if start.elapsed() > limit {
                    crate::log::error(format!("whisper-cli took longer than {} s: stopping it.", limit.as_secs()));
                    timed_out.store(true, std::sync::atomic::Ordering::Relaxed);
                    kill(pid);
                    break;
                }
                std::thread::sleep(Duration::from_millis(200));
            }
        });
    }

    // stderr has progress and timings (the text itself goes to stdout, which is discarded).
    let mut tail: Vec<String> = Vec::new();
    if let Some(stderr) = child.stderr.take() {
        for line in BufReader::new(stderr).split(b'\n') {
            let Ok(line) = line else { break };
            let line = String::from_utf8_lossy(&line).trim().to_string();
            if let Some(p) = line.split("progress =").nth(1) {
                if let Ok(n) = p.trim().trim_end_matches('%').trim().parse::<u32>() {
                    progress(n);
                }
                continue;
            }
            if line.contains("system_info")
                || line.contains("total time")
                || line.contains("encode time")
                || line.contains("decode time")
            {
                crate::log::info(format!("whisper: {line}"));
            }
            tail.push(line);
            if tail.len() > 12 {
                tail.remove(0);
            }
        }
    }
    let status = child.wait().map_err(|e| e.to_string())?;
    watchdog_done.store(true, std::sync::atomic::Ordering::Relaxed);
    let seconds = started.elapsed().as_secs_f64();
    if stop
        .cancel
        .as_ref()
        .is_some_and(|c| c.load(std::sync::atomic::Ordering::Relaxed))
    {
        return Err(CANCELLED.into());
    }
    if timed_out.load(std::sync::atomic::Ordering::Relaxed) {
        return Err(format!(
            "a transcrição passou do limite de {} s e foi interrompida (o processador pode ser lento demais para o modelo)",
            limit.as_secs()
        ));
    }
    if !status.success() {
        // 0xC000001D: illegal instruction. whisper-cli is built for processors with AVX2.
        if status.code() == Some(0xC000_001Du32 as i32) {
            crate::log::error("whisper-cli stopped with an illegal instruction: this processor has no AVX2.");
            return Err("este processador não tem as instruções AVX2 de que a versão de teste precisa".into());
        }
        let detail: Vec<&String> = tail.iter().filter(|l| l.contains("error") || l.contains("failed")).collect();
        crate::log::error(format!("whisper-cli failed ({status}); last lines: {detail:?}"));
        return Err(format!("whisper-cli failed ({status})"));
    }
    let bytes = std::fs::read(&json_path).map_err(|e| format!("whisper-cli wrote no result: {e}"))?;
    let _ = std::fs::remove_file(&json_path);
    let phrase = prosa_core::whisper::parse(&bytes)?;
    Ok(Transcribed { phrase, seconds })
}

pub fn kill(pid: u32) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let _ = Command::new("taskkill")
            .args(["/PID", &pid.to_string(), "/T", "/F"])
            .creation_flags(0x0800_0000)
            .status();
    }
    #[cfg(not(windows))]
    {
        let _ = Command::new("kill").arg(pid.to_string()).status();
    }
}

/// A session path relative to the data folder, with forward slashes (whisper-cli accepts them).
pub fn relative_to_data(path: &Path) -> Option<String> {
    let rel = path.strip_prefix(crate::paths::data_dir()).ok()?;
    Some(rel.to_string_lossy().replace('\\', "/"))
}
