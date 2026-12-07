//! From a recorded session to the `.md` (MeetingProcessor in Processing.swift).
//! If transcription fails, the session stays on disk and can be processed again.

use crate::audio::{MIC_FILE, SYSTEM_FILE};
use crate::session::Meta;
use crate::settings::Settings;
use prosa_core::glossary::Glossary;
use prosa_core::markdown;
use prosa_core::strings;
use prosa_core::transcript::{self, Phrase};
use std::path::{Path, PathBuf};
use std::time::Instant;

pub struct Outcome {
    pub file: PathBuf,
    pub minutes_written: bool,
    pub failure: Option<String>,
}

/// A track whose loudest sample is below this (about -66 dBFS) has nothing to transcribe:
/// Whisper would only invent text in the silence.
const SILENT_PEAK: f32 = 0.0005;

pub fn process(dir: &Path, settings: &Settings, progress: &dyn Fn(String)) -> Result<Outcome, String> {
    let _awake = crate::machine::KeepAwake::new();
    let meta = Meta::load(dir).ok_or("the session has no meta.json")?;
    let s = strings::for_code(&meta.language);
    let pt = s.code == "pt";
    if !crate::engine::model_ready() {
        return Err(if pt {
            "o modelo de fala ainda não foi baixado (Configurações)".into()
        } else {
            "the speech model has not been downloaded yet (Settings)".into()
        });
    }

    let started = Instant::now();
    let mut warnings = meta.warnings.clone();
    let mut phrases: [Phrase; 2] = [Phrase::default(), Phrase::default()];
    let mut audio_seconds = 0f64;
    let mut transcribe_seconds = 0f64;
    let mut peaks = [0f32; 2];
    for (i, (file, label)) in [(MIC_FILE, "microphone"), (SYSTEM_FILE, "system")].into_iter().enumerate() {
        let path = dir.join(file);
        if !path.exists() {
            crate::log::info(format!("{label}: no track."));
            continue;
        }
        let _ = crate::wav::repair(&path);
        let (seconds, peak) = crate::wav::measure(&path)?;
        audio_seconds = audio_seconds.max(seconds);
        peaks[i] = peak;
        if peak < SILENT_PEAK {
            crate::log::info(format!("{label}: {seconds:.0} s, silent (peak {peak:.5}); not transcribed."));
            continue;
        }
        let relative = crate::engine::relative_to_data(&path).ok_or("the session is outside the data folder")?;
        let who = if i == 0 {
            if pt {
                "você"
            } else {
                "you"
            }
        } else if pt {
            "reunião"
        } else {
            "meeting"
        };
        progress(format!("{} ({who})…", if pt { "Transcrevendo" } else { "Transcribing" }));
        let result = crate::engine::transcribe(
            &relative,
            s.code,
            seconds,
            crate::machine::whisper_threads(),
            &crate::engine::Stop::default(),
            |p| progress(format!("{} ({who}) {p}%", if pt { "Transcrevendo" } else { "Transcribing" })),
        )?;
        crate::log::info(format!(
            "Measurement: {label} track, {seconds:.1} s of audio transcribed in {:.1} s (ratio {:.2}), {} words, {} threads.",
            result.seconds,
            result.seconds / seconds.max(0.1),
            result.phrase.words.len(),
            crate::machine::whisper_threads()
        ));
        transcribe_seconds += result.seconds;
        phrases[i] = result.phrase;
    }
    if peaks[0] < SILENT_PEAK && dir.join(MIC_FILE).exists() {
        warnings.push(if pt {
            "O microfone gravou só silêncio. Confira em Configurações do Windows › Privacidade e segurança › Microfone se aplicativos da área de trabalho podem usar o microfone.".into()
        } else {
            "The microphone recorded only silence. Check Windows Settings › Privacy & security › Microphone: desktop apps must be allowed to use it.".into()
        });
    }

    let glossary = std::fs::read_to_string(crate::paths::glossary_file())
        .map(|t| Glossary::parse(&t))
        .unwrap_or_default();
    let voices = if settings.separate_voices && !phrases[1].words.is_empty() {
        separate_voices(dir, audio_seconds, pt, progress)
    } else {
        Vec::new()
    };
    let lines: Vec<_> = transcript::build(&phrases[0..1], &phrases[1..2], &voices)
        .into_iter()
        .map(|mut l| {
            l.text = glossary.apply(&l.text);
            l
        })
        .collect();
    let transcript_md = transcript::markdown(&lines, s);
    let duration = meta
        .end
        .map(|e| (e - meta.start).num_milliseconds() as f64 / 1000.0)
        .unwrap_or(audio_seconds)
        .max(audio_seconds);
    crate::log::info(format!(
        "Measurement: meeting of {duration:.0} s transcribed in {transcribe_seconds:.0} s in all (transcription time / audio duration = {:.2}); {} lines; {} cores, {}.",
        transcribe_seconds / duration.max(0.1),
        lines.len(),
        crate::machine::logical_processors(),
        crate::machine::describe()
    ));

    let mut minutes = None;
    let mut failure = None;
    if lines.is_empty() {
        failure = Some(if pt {
            "nenhuma fala foi reconhecida na gravação".to_string()
        } else {
            "no speech was recognized in the recording".to_string()
        });
    } else {
        match crate::ai::connection(settings) {
            Ok(None) => {
                failure = Some(if pt {
                    "nenhuma IA escolhida para o resumo: escolha uma em Configurações, se quiser".into()
                } else {
                    "no AI is set up to write the minutes: choose one in Settings, if you want".into()
                })
            }
            Err(e) => failure = Some(e),
            Ok(Some(conn)) => {
                progress(if pt {
                    "Escrevendo o resumo…".into()
                } else {
                    "Writing the minutes…".into()
                });
                let context = format!(
                    "Meeting date: {}. Approximate duration: {}.",
                    strings::title_date(meta.local_start(), "en"),
                    transcript::elapsed(duration)
                );
                let t = Instant::now();
                match crate::ai::generate(&conn, &transcript_md, &context, s, &glossary.terms) {
                    Ok(m) => {
                        crate::log::info(format!(
                            "Minutes written by {} in {:.0} s.",
                            conn.label(),
                            t.elapsed().as_secs_f64()
                        ));
                        minutes = Some(m);
                    }
                    Err(e) => {
                        crate::log::error(format!("Could not write the minutes: {e}"));
                        failure = Some(e);
                    }
                }
            }
        }
    }

    std::fs::create_dir_all(crate::paths::minutes_dir()).map_err(|e| format!("could not create the minutes folder: {e}"))?;
    let base = markdown::file_base(meta.local_start());
    let file = unique_file(&crate::paths::minutes_dir(), &base, "md");
    let file_stem = file.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or(base);

    let words = transcript::word_count(&lines);
    let broken = transcript::looks_broken(words, duration);
    if settings.keep_audio || broken {
        let _ = std::fs::create_dir_all(crate::paths::audio_dir());
        let mut kept = Vec::new();
        for (source, suffix) in [(MIC_FILE, "you"), (SYSTEM_FILE, "meeting")] {
            let from = dir.join(source);
            if from.exists() {
                let name = format!("{file_stem}_{suffix}.wav");
                if std::fs::copy(&from, crate::paths::audio_dir().join(&name)).is_ok() {
                    kept.push(name);
                }
            }
        }
        if broken {
            crate::log::error(format!(
                "Little speech recognized ({words} words in {duration:.0} s); audio kept."
            ));
            warnings.push(if pt {
                format!("Só {words} palavra(s) reconhecida(s) em {} de gravação: algo deve ter dado errado com o áudio. O áudio ficou guardado na pasta Audio, ao lado deste arquivo ({}).", transcript::elapsed(duration), kept.join(", "))
            } else {
                format!("Only {words} word(s) were recognized in {} of recording: something probably went wrong with the audio. The audio was kept in the Audio folder next to this file ({}).", transcript::elapsed(duration), kept.join(", "))
            });
        }
    }

    let named = markdown::naming_speakers(
        &transcript_md,
        minutes
            .as_ref()
            .map(|m: &prosa_core::minutes::Minutes| &m.speakers[..])
            .unwrap_or(&[]),
    );
    let md = markdown::render(
        &markdown::title(meta.local_start(), s),
        s,
        minutes.as_ref(),
        failure.as_deref(),
        &named,
        &warnings,
    );
    std::fs::write(&file, md.as_bytes()).map_err(|e| format!("could not save the minutes: {e}"))?;
    crate::log::info(format!(
        "Minutes saved ({} lines, {:.0} s in all).",
        lines.len(),
        started.elapsed().as_secs_f64()
    ));
    let _ = std::fs::remove_dir_all(dir);
    Ok(Outcome {
        file,
        minutes_written: minutes.is_some(),
        failure,
    })
}

fn unique_file(folder: &Path, base: &str, ext: &str) -> PathBuf {
    let mut path = folder.join(format!("{base}.{ext}"));
    let mut n = 2;
    while path.exists() {
        path = folder.join(format!("{base}_{n}.{ext}"));
        n += 1;
    }
    path
}

/// Who spoke when in the meeting track. Any failure (no internet for the first download, the
/// program missing) is logged and gives no turns: the minutes then say [Meeting], as before.
fn separate_voices(dir: &Path, audio_seconds: f64, pt: bool, progress: &dyn Fn(String)) -> Vec<prosa_core::voices::VoiceTurn> {
    let path = dir.join(SYSTEM_FILE);
    let Some(relative) = crate::engine::relative_to_data(&path) else {
        return Vec::new();
    };
    if !crate::voices::models_ready() {
        let mb = crate::voices::total_mb();
        crate::log::info(format!(
            "Voices: the models ({mb} MB) are not here yet; downloading them once."
        ));
        let shown = |done: u64, total: u64| {
            let percent = (done * 100).checked_div(total).unwrap_or(0);
            progress(if pt {
                format!("Baixando os modelos de separação por voz ({mb} MB, só desta vez) {percent}%")
            } else {
                format!("Downloading the voice separation models ({mb} MB, only this once) {percent}%")
            })
        };
        if let Err(e) = crate::voices::download_models(&shown) {
            crate::log::error(format!(
                "Voices: could not download the models ({e}); the meeting stays [Meeting]."
            ));
            return Vec::new();
        }
    }
    progress(if pt {
        "Separando as vozes da reunião…".into()
    } else {
        "Telling the voices in the meeting apart…".into()
    });
    match crate::voices::separate(&relative, audio_seconds) {
        Ok(result) => result.turns,
        Err(e) => {
            crate::log::error(format!("Voices: {e}; the meeting stays [Meeting]."));
            Vec::new()
        }
    }
}
