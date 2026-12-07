//! Builds the transcript from the two tracks (TranscriptBuilder.swift):
//! - [You]: what came from the microphone;
//! - [Meeting]: what came from the system audio, or [Person 1], [Person 2]… when voice
//!   separation told two or more people apart in it (crate::voices).
//!
//! It also removes "echo": on speakers instead of headphones, the microphone also picks up the
//! other people. Their speech is already (cleanly) in the system track, so stretches of the
//! microphone track that repeat, at the same moment, the words of the system track are dropped.

use crate::strings::MinutesStrings;
use crate::text::normalize;
use crate::voices::{self, VoiceTurn};

#[derive(Debug, Clone, PartialEq)]
pub struct TimedWord {
    pub start: f64,
    pub end: f64,
    /// Text as returned by the recognizer (may include a leading space and trailing punctuation).
    pub text: String,
}

impl TimedWord {
    pub fn new(start: f64, end: f64, text: &str) -> Self {
        Self {
            start,
            end,
            text: text.to_string(),
        }
    }
}

/// One stretch the recognizer returned; sentences never cross from one phrase to the next.
#[derive(Debug, Clone, Default)]
pub struct Phrase {
    pub words: Vec<TimedWord>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Speaker {
    You,
    Meeting,
    /// One person in the meeting track, told apart by voice (numbered from 1).
    Person(u32),
}

impl Speaker {
    pub fn label(self, strings: &MinutesStrings) -> String {
        match self {
            Speaker::You => strings.you.to_string(),
            Speaker::Meeting => strings.meeting.to_string(),
            Speaker::Person(n) => strings.person.replace("%d", &n.to_string()),
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct TranscriptLine {
    pub start: f64,
    pub end: f64,
    pub speaker: Speaker,
    pub text: String,
}

/// Time window (s) in which a microphone word counts as an echo of the system track.
pub const ECHO_WINDOW: f64 = 1.2;
/// Runs of at least this many repeated words in a row count as echo.
pub const ECHO_MIN_RUN: usize = 3;
/// If this share of a microphone sentence is echo, the whole sentence is dropped.
pub const ECHO_SENTENCE_RATIO: f64 = 0.6;

/// `voices`: who spoke when in the system track. With two or more people its lines are split by
/// person instead of [Meeting]; with one person, or none (separation off or failed), [Meeting].
pub fn build(mic: &[Phrase], system: &[Phrase], voices: &[VoiceTurn]) -> Vec<TranscriptLine> {
    let mut system_words: Vec<TimedWord> = system.iter().flat_map(|p| p.words.iter().cloned()).collect();
    system_words.sort_by(|a, b| a.start.total_cmp(&b.start));
    let mic_sentences = remove_echo(&sentences(mic, 1.5), &system_words);
    let system_sentences = sentences(system, 1.5);

    let mut lines: Vec<TranscriptLine> = mic_sentences.iter().filter_map(|s| make_line(s, Speaker::You)).collect();
    if voices::people(voices) >= 2 {
        for sentence in &system_sentences {
            for (person, words) in voices::split_by_voice(sentence, voices) {
                lines.extend(make_line(&words, Speaker::Person(person)));
            }
        }
    } else {
        lines.extend(system_sentences.iter().filter_map(|s| make_line(s, Speaker::Meeting)));
    }
    lines.sort_by(|a, b| a.start.total_cmp(&b.start));

    // Merge consecutive sentences from the same speaker so it reads naturally.
    let mut merged: Vec<TranscriptLine> = Vec::new();
    for line in lines {
        if let Some(last) = merged.last_mut() {
            if last.speaker == line.speaker
                && line.start - last.end < 2.0
                && last.text.chars().count() + line.text.chars().count() < 700
            {
                last.text.push(' ');
                last.text.push_str(&line.text);
                last.end = last.end.max(line.end);
                continue;
            }
        }
        merged.push(line);
    }
    merged
}

pub fn word_count(lines: &[TranscriptLine]) -> usize {
    lines.iter().map(|l| l.text.split_whitespace().count()).sum()
}

/// "00:01:05", like Formatting.clock on the Mac.
pub fn clock(seconds: f64) -> String {
    let total = seconds.max(0.0).floor() as u64;
    format!("{:02}:{:02}:{:02}", total / 3600, (total % 3600) / 60, total % 60)
}

/// "01:05" or "1:01:05", like Formatting.elapsed on the Mac.
pub fn elapsed(seconds: f64) -> String {
    let total = seconds.max(0.0).floor() as u64;
    let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60);
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

pub fn markdown(lines: &[TranscriptLine], strings: &MinutesStrings) -> String {
    lines
        .iter()
        .map(|l| format!("**[{}] [{}]:** {}", clock(l.start), l.speaker.label(strings), l.text))
        .collect::<Vec<_>>()
        .join("\n\n")
}

/// Splits into sentences at punctuation or long pauses.
pub fn sentences(phrases: &[Phrase], max_pause: f64) -> Vec<Vec<TimedWord>> {
    let mut output = Vec::new();
    for phrase in phrases {
        let mut current: Vec<TimedWord> = Vec::new();
        for word in &phrase.words {
            if let Some(last) = current.last() {
                if word.start - last.end > max_pause {
                    output.push(std::mem::take(&mut current));
                }
            }
            current.push(word.clone());
            if let Some(c) = word.text.trim().chars().last() {
                if ".?!…。？！".contains(c) {
                    output.push(std::mem::take(&mut current));
                }
            }
        }
        if !current.is_empty() {
            output.push(current);
        }
    }
    output
}

fn make_line(words: &[TimedWord], speaker: Speaker) -> Option<TranscriptLine> {
    let first = words.first()?;
    let last = words.last()?;
    let joined: String = words.iter().map(|w| w.text.as_str()).collect();
    let text = joined.split_whitespace().collect::<Vec<_>>().join(" ");
    if text.is_empty() || !text.chars().any(|c| c.is_alphanumeric()) {
        return None;
    }
    Some(TranscriptLine {
        start: first.start,
        end: last.end,
        speaker,
        text,
    })
}

struct SystemToken {
    start: f64,
    end: f64,
    token: String,
}

pub fn remove_echo(mic_sentences: &[Vec<TimedWord>], system_words: &[TimedWord]) -> Vec<Vec<TimedWord>> {
    if system_words.is_empty() {
        return mic_sentences.to_vec();
    }
    let system: Vec<SystemToken> = system_words
        .iter()
        .map(|w| SystemToken {
            start: w.start,
            end: w.end,
            token: normalize(&w.text),
        })
        .collect();
    let first_index = |time: f64| system.partition_point(|t| t.start < time);

    let is_echo = |word: &TimedWord, token: &str| -> bool {
        if token.is_empty() {
            return false;
        }
        let mut i = first_index(word.start - ECHO_WINDOW - 5.0);
        while i < system.len() && system[i].start <= word.end + ECHO_WINDOW {
            if system[i].end >= word.start - ECHO_WINDOW && system[i].token == token {
                return true;
            }
            i += 1;
        }
        false
    };

    let overlaps_system_speech = |start: f64, end: f64| -> bool {
        let mut i = first_index(start - 5.0);
        while i < system.len() && system[i].start < end {
            if system[i].end > start && !system[i].token.is_empty() {
                return true;
            }
            i += 1;
        }
        false
    };

    // No other speech of yours within 1.5 s before or after.
    let mut mic_words: Vec<&TimedWord> = mic_sentences.iter().flatten().collect();
    mic_words.sort_by(|a, b| a.start.total_cmp(&b.start));
    let is_isolated = |start: f64, end: f64| -> bool {
        !mic_words
            .iter()
            .any(|w| (w.end <= start && start - w.end < 1.5) || (w.start >= end && w.start - end < 1.5))
    };

    let mut result = Vec::new();
    for sentence in mic_sentences {
        let tokens: Vec<String> = sentence.iter().map(|w| normalize(&w.text)).collect();
        let flags: Vec<bool> = sentence.iter().zip(&tokens).map(|(w, t)| is_echo(w, t)).collect();
        let real: Vec<usize> = (0..tokens.len()).filter(|&i| !tokens[i].is_empty()).collect();
        let total = real.len();
        if total == 0 {
            continue;
        }
        let echoed = real.iter().filter(|&&i| flags[i]).count();

        // Short sentences (1–2 words) go if they are echo, or if they are isolated and land on top
        // of someone else's speech (sound leaking from the speakers, recognized as a stray word).
        if total <= 2 {
            if echoed == total {
                continue;
            }
            let (first, last) = (&sentence[0], &sentence[sentence.len() - 1]);
            if is_isolated(first.start, last.end) && overlaps_system_speech(first.start, last.end) {
                continue;
            }
            result.push(sentence.clone());
            continue;
        }
        // A sentence mostly repeated from the system track is echo.
        if echoed as f64 / total as f64 >= ECHO_SENTENCE_RATIO {
            continue;
        }
        // Remove only repeated runs (you talking over an echo).
        let mut remove = vec![false; sentence.len()];
        let mut pos = 0;
        while pos < real.len() {
            if !flags[real[pos]] {
                pos += 1;
                continue;
            }
            let mut end = pos;
            while end < real.len() && flags[real[end]] {
                end += 1;
            }
            if end - pos >= ECHO_MIN_RUN {
                remove[real[pos]..=real[end - 1]].fill(true);
            }
            pos = end;
        }
        let kept: Vec<TimedWord> = sentence
            .iter()
            .enumerate()
            .filter(|(i, _)| !remove[*i])
            .map(|(_, w)| w.clone())
            .collect();
        let kept_tokens = kept.iter().filter(|w| !normalize(&w.text).is_empty()).count();
        if kept_tokens >= 2 {
            result.push(kept);
        }
    }
    result
}

/// True when a recording of at least 2 minutes produced fewer than 5 words per minute.
/// A real conversation gives well over 50; this only happens when the audio was broken.
pub fn looks_broken(word_count: usize, duration: f64) -> bool {
    duration >= 120.0 && (word_count as f64) < duration / 60.0 * 5.0
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::strings::ENGLISH;

    fn phrase(words: &[(f64, &str)]) -> Phrase {
        Phrase {
            words: words.iter().map(|(t, w)| TimedWord::new(*t, *t + 0.3, w)).collect(),
        }
    }

    #[test]
    fn labels_tracks_and_orders_by_time() {
        let mic = [phrase(&[
            (5.0, " Morning."),
            (5.4, " I"),
            (5.8, " brought"),
            (6.2, " numbers."),
        ])];
        let sys = [phrase(&[(0.0, " Good"), (0.4, " morning,"), (0.8, " everyone.")])];
        let lines = build(&mic, &sys, &[]);
        assert_eq!(lines.len(), 2);
        assert_eq!(lines[0].speaker, Speaker::Meeting);
        assert_eq!(lines[1].speaker, Speaker::You);
        assert_eq!(lines[1].text, "Morning. I brought numbers.");
        assert_eq!(
            markdown(&lines, &ENGLISH),
            "**[00:00:00] [Meeting]:** Good morning, everyone.\n\n**[00:00:05] [You]:** Morning. I brought numbers."
        );
    }

    #[test]
    fn splits_the_meeting_track_by_voice() {
        let sys = [phrase(&[
            (0.0, " Bom"),
            (0.4, " dia"),
            (0.8, " a"),
            (1.2, " todos."),
            (3.0, " Oi,"),
            (3.4, " tudo"),
            (3.8, " bem?"),
        ])];
        let voices = [
            VoiceTurn {
                start: 0.0,
                end: 2.0,
                person: 1,
            },
            VoiceTurn {
                start: 2.8,
                end: 4.5,
                person: 2,
            },
        ];
        let pt = crate::strings::for_code("pt");
        let lines = build(&[], &sys, &voices);
        assert_eq!(
            markdown(&lines, pt),
            "**[00:00:00] [Pessoa 1]:** Bom dia a todos.\n\n**[00:00:03] [Pessoa 2]:** Oi, tudo bem?"
        );
        // One voice stays [Reunião].
        let one = build(&[], &sys, &voices[..1]);
        assert_eq!(one.len(), 1);
        assert_eq!(one[0].speaker, Speaker::Meeting);
    }

    #[test]
    fn drops_echo_of_the_system_track() {
        let sys = [phrase(&[
            (1.0, " we"),
            (1.3, " need"),
            (1.6, " to"),
            (1.9, " review"),
            (2.2, " the"),
            (2.5, " timeline."),
        ])];
        // The microphone hears the same words a moment later.
        let mic = [phrase(&[
            (1.2, " we"),
            (1.5, " need"),
            (1.8, " to"),
            (2.1, " review"),
            (2.4, " the"),
            (2.7, " timeline."),
        ])];
        let lines = build(&mic, &sys, &[]);
        assert_eq!(lines.len(), 1);
        assert_eq!(lines[0].speaker, Speaker::Meeting);
    }

    #[test]
    fn keeps_a_lone_yes_after_a_question() {
        let sys = [phrase(&[(0.0, " Can"), (0.3, " you"), (0.6, " do"), (0.9, " it?")])];
        let mic = [phrase(&[(3.0, " Yes.")])];
        let lines = build(&mic, &sys, &[]);
        assert_eq!(lines.len(), 2);
        assert_eq!(lines[1].text, "Yes.");
    }

    #[test]
    fn splits_sentences_on_long_pauses() {
        let p = phrase(&[(0.0, " one"), (0.4, " two"), (3.0, " three")]);
        assert_eq!(sentences(&[p], 1.5).len(), 2);
    }

    #[test]
    fn clock_and_elapsed() {
        assert_eq!(clock(65.9), "00:01:05");
        assert_eq!(elapsed(3665.0), "1:01:05");
        assert_eq!(elapsed(65.0), "01:05");
    }

    #[test]
    fn broken_recording() {
        assert!(looks_broken(3, 600.0));
        assert!(!looks_broken(3, 60.0));
        assert!(!looks_broken(500, 600.0));
    }
}
