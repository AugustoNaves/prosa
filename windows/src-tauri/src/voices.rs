//! Tells the people in the meeting track apart by their voices (speaker diarization), on this PC.
//!
//! Runs sherpa-onnx-offline-speaker-diarization.exe (sherpa-onnx, Apache-2.0, with ONNX Runtime,
//! MIT), installed in the `sherpa` folder next to Prosa.exe, with two models downloaded the first
//! time they are needed into %LOCALAPPDATA%\Prosa\models\voices, each checked by its SHA-256:
//! - pyannote segmentation 3.0 (MIT), who speaks when;
//! - WeSpeaker ResNet34-LM trained on VoxCeleb (CC-BY-4.0), what each voice sounds like.
//!
//! The audio never leaves the PC. If anything fails, the minutes still come out, with [Meeting].

use prosa_core::voices::{self, VoiceTurn};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

pub struct VoiceModel {
    pub file: &'static str,
    pub url: &'static str,
    pub sha256: &'static str,
    pub bytes: u64,
}

/// Each address names a fixed revision on Hugging Face, so the file behind it never changes (the
/// sherpa-onnx release assets are replaced from time to time, which a SHA-256 check then refuses).
pub const MODELS: [VoiceModel; 2] = [
    VoiceModel {
        file: "pyannote-segmentation-3.0.onnx",
        url: "https://huggingface.co/csukuangfj/sherpa-onnx-pyannote-segmentation-3-0/resolve/9403a6902bb58e3d5ae8c7e77c3422de279db2e0/model.onnx",
        sha256: "220ad67ca923bef2fa91f2390c786097bf305bceb5e261d4af67b38e938e1079",
        bytes: 5_992_913,
    },
    VoiceModel {
        file: "wespeaker-voxceleb-resnet34-LM.onnx",
        url: "https://huggingface.co/csukuangfj/speaker-embedding-models/resolve/a8055d6daef723a6a4ecf4de233708575bf4994f/wespeaker_en_voxceleb_resnet34_LM.onnx",
        sha256: "e9848563da86f263117134dfd7ad63c92355b37de492b55e325400c9d9c39012",
        bytes: 26_530_550,
    },
];

/// Distance threshold for joining voices into one person (sherpa-onnx's default; larger means
/// fewer people).
const CLUSTER_THRESHOLD: f64 = 0.5;

pub fn total_mb() -> u64 {
    MODELS.iter().map(|m| m.bytes).sum::<u64>().div_ceil(1_000_000)
}

pub fn voices_dir() -> PathBuf {
    crate::paths::models_dir().join("voices")
}

/// sherpa-onnx-offline-speaker-diarization.exe, installed with Prosa (next to its two DLLs).
pub fn program() -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    let dir = exe.parent().map(PathBuf::from).unwrap_or_default();
    dir.join("sherpa").join("sherpa-onnx-offline-speaker-diarization.exe")
}

/// A model is only saved under its final name after its SHA-256 matched.
pub fn models_ready() -> bool {
    MODELS.iter().all(|m| {
        std::fs::metadata(voices_dir().join(m.file))
            .map(|f| f.len() == m.bytes)
            .unwrap_or(false)
    })
}

/// Downloads what is missing, each file to a temporary name, checked by SHA-256 before it gets
/// its name. `progress(done, total)` counts bytes across both files.
pub fn download_models(progress: &dyn Fn(u64, u64)) -> Result<(), String> {
    std::fs::create_dir_all(voices_dir()).map_err(|e| e.to_string())?;
    let total: u64 = MODELS.iter().map(|m| m.bytes).sum();
    let mut before = 0u64;
    for model in &MODELS {
        let path = voices_dir().join(model.file);
        if std::fs::metadata(&path).map(|f| f.len() == model.bytes).unwrap_or(false) {
            before += model.bytes;
            continue;
        }
        crate::log::info(format!("Voices: downloading {} from {}.", model.file, model.url));
        let part = path.with_extension("part");
        let agent = crate::ai::agent(Duration::from_secs(60));
        let response = agent.get(model.url).call().map_err(|e| format!("download failed: {e}"))?;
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
                progress(before + done, total);
                last = Instant::now();
            }
        }
        file.flush().map_err(|e| e.to_string())?;
        drop(file);
        let digest: String = hasher.finalize().iter().map(|b| format!("{b:02x}")).collect();
        if digest != model.sha256 {
            let _ = std::fs::remove_file(&part);
            crate::log::error(format!(
                "Voices: {} SHA-256 mismatch ({done} bytes): got {digest}.",
                model.file
            ));
            return Err("o arquivo baixado não bateu com o SHA-256 esperado e foi apagado".into());
        }
        std::fs::rename(&part, &path).map_err(|e| e.to_string())?;
        before += model.bytes;
        progress(before, total);
    }
    crate::log::info(format!("Voices: models ready ({total} bytes, SHA-256 checked)."));
    Ok(())
}

pub struct Separated {
    pub turns: Vec<VoiceTurn>,
    pub seconds: f64,
}

/// Who spoke when in a 16 kHz WAV, people numbered from 1 in order of first appearance.
/// `relative_wav` is relative to %LOCALAPPDATA%\Prosa (the program reads ANSI arguments, so
/// paths with accents would break; the models are given the same way).
pub fn separate(relative_wav: &str, audio_seconds: f64) -> Result<Separated, String> {
    let exe = program();
    if !exe.exists() {
        return Err(format!("the voice separation program was not found ({})", exe.display()));
    }
    let threads = crate::machine::whisper_threads().to_string();
    let args = [
        format!("--segmentation.pyannote-model=models/voices/{}", MODELS[0].file),
        format!("--segmentation.num-threads={threads}"),
        format!("--embedding.model=models/voices/{}", MODELS[1].file),
        format!("--embedding.num-threads={threads}"),
        format!("--clustering.cluster-threshold={CLUSTER_THRESHOLD}"),
        relative_wav.to_string(),
    ];
    crate::log::info(format!(
        "Voices: sherpa-onnx {} ({audio_seconds:.0} s of audio).",
        args.join(" ")
    ));
    let mut command = Command::new(&exe);
    command
        .current_dir(crate::paths::data_dir())
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let started = Instant::now();
    let child = command
        .spawn()
        .map_err(|e| format!("could not start the voice separation: {e}"))?;
    let pid = child.id();
    // Measured on CI at well under a tenth of the audio; this limit only stops a stuck process.
    let limit = Duration::from_secs_f64(audio_seconds * 2.0 + 300.0);
    let finished = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    {
        let finished = finished.clone();
        std::thread::spawn(move || {
            let start = Instant::now();
            while !finished.load(std::sync::atomic::Ordering::Relaxed) {
                if start.elapsed() > limit {
                    crate::log::error(format!("Voices: took longer than {} s, stopping.", limit.as_secs()));
                    crate::engine::kill(pid);
                    break;
                }
                std::thread::sleep(Duration::from_millis(500));
            }
        });
    }
    let output = child.wait_with_output().map_err(|e| e.to_string());
    finished.store(true, std::sync::atomic::Ordering::Relaxed);
    let output = output?;
    let seconds = started.elapsed().as_secs_f64();
    let text = format!(
        "{}\n{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    if !output.status.success() {
        let tail: Vec<&str> = text.lines().rev().take(6).collect();
        crate::log::error(format!(
            "Voices: sherpa-onnx failed ({}); last lines: {tail:?}",
            output.status
        ));
        return Err(format!("voice separation failed ({})", output.status));
    }
    let turns = voices::number(&voices::parse_sherpa(&text));
    let people = voices::people(&turns);
    crate::log::info(format!(
        "Measurement: voices, {people} {} told apart in {audio_seconds:.1} s of audio in {seconds:.1} s (ratio {:.3}).",
        if people == 1 { "person" } else { "people" },
        seconds / audio_seconds.max(0.1)
    ));
    Ok(Separated { turns, seconds })
}

/// For `Prosa --voices <wav>` (CI and support): downloads the models if needed and separates.
pub fn cli(wav: &std::path::Path) -> Result<String, String> {
    let wav = std::fs::canonicalize(wav).map_err(|e| e.to_string())?;
    let data = std::fs::canonicalize(crate::paths::data_dir()).map_err(|e| e.to_string())?;
    let relative = wav
        .strip_prefix(&data)
        .map_err(|_| "the WAV must be inside %LOCALAPPDATA%\\Prosa".to_string())?
        .to_string_lossy()
        .replace('\\', "/");
    if !models_ready() {
        let t = Instant::now();
        download_models(&|_, _| {})?;
        crate::log::info(format!("Voices: models downloaded in {:.1} s.", t.elapsed().as_secs_f64()));
    }
    let (audio, _) = crate::wav::measure(&wav)?;
    let result = separate(&relative, audio)?;
    Ok(format!(
        "people={} seconds={:.2} audio={:.1} turns={}",
        voices::people(&result.turns),
        result.seconds,
        audio,
        result.turns.len()
    ))
}
