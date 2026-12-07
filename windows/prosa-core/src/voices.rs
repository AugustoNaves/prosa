//! Who spoke when in the meeting track (voice separation), and how the words of a sentence are
//! split among the voices. Same rules as the Mac (VoiceSeparation.swift, TranscriptBuilder.swift):
//! - people are numbered 1, 2, 3… in the order they first speak;
//! - each word goes to the voice speaking at its middle, or to the nearest turn within 1 s;
//! - a change of voice shorter than two words is noise and is smoothed into the run before it.

use crate::transcript::TimedWord;

/// A stretch of the meeting track spoken by one voice.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct VoiceTurn {
    pub start: f64,
    pub end: f64,
    /// Numbered from 1 in order of first appearance.
    pub person: u32,
}

/// How far (s) from a turn a word with no voice under it still goes to that turn.
pub const NEAREST_TURN: f64 = 1.0;

/// Reads the lines "0.318 -- 6.865 speaker_00" (optionally followed by "confidence=…") that
/// sherpa-onnx-offline-speaker-diarization prints, ignoring everything else.
pub fn parse_sherpa(output: &str) -> Vec<(f64, f64, String)> {
    output
        .lines()
        .filter_map(|line| {
            let mut parts = line.split_whitespace();
            let start: f64 = parts.next()?.parse().ok()?;
            if parts.next()? != "--" {
                return None;
            }
            let end: f64 = parts.next()?.parse().ok()?;
            let speaker = parts.next()?;
            if !speaker.starts_with("speaker_") {
                return None;
            }
            Some((start, end, speaker.to_string()))
        })
        .collect()
}

/// Renumbers the speakers 1, 2, 3… in the order they first speak, and sorts the turns.
pub fn number(segments: &[(f64, f64, String)]) -> Vec<VoiceTurn> {
    let mut sorted: Vec<&(f64, f64, String)> = segments.iter().filter(|s| s.1 > s.0).collect();
    sorted.sort_by(|a, b| a.0.total_cmp(&b.0));
    let mut numbers: Vec<&str> = Vec::new();
    sorted
        .into_iter()
        .map(|(start, end, speaker)| {
            let person = match numbers.iter().position(|s| *s == speaker.as_str()) {
                Some(i) => i + 1,
                None => {
                    numbers.push(speaker);
                    numbers.len()
                }
            };
            VoiceTurn {
                start: *start,
                end: *end,
                person: person as u32,
            }
        })
        .collect()
}

/// How many different people the turns have.
pub fn people(voices: &[VoiceTurn]) -> usize {
    let mut seen: Vec<u32> = voices.iter().map(|v| v.person).collect();
    seen.sort_unstable();
    seen.dedup();
    seen.len()
}

/// The voice speaking at `time` (the shortest turn, when turns overlap), else the nearest turn
/// within a second.
pub fn person_at(time: f64, voices: &[VoiceTurn]) -> Option<u32> {
    if let Some(inside) = voices
        .iter()
        .filter(|v| v.start <= time && time <= v.end)
        .min_by(|a, b| (a.end - a.start).total_cmp(&(b.end - b.start)))
    {
        return Some(inside.person);
    }
    voices
        .iter()
        .map(|v| (v.person, (v.start - time).abs().min((v.end - time).abs())))
        .min_by(|a, b| a.1.total_cmp(&b.1))
        .filter(|(_, gap)| *gap <= NEAREST_TURN)
        .map(|(person, _)| person)
}

/// Splits a sentence of the meeting track where the voice changes.
pub fn split_by_voice(words: &[TimedWord], voices: &[VoiceTurn]) -> Vec<(u32, Vec<TimedWord>)> {
    if words.is_empty() {
        return Vec::new();
    }
    let mut people: Vec<Option<u32>> = words.iter().map(|w| person_at((w.start + w.end) / 2.0, voices)).collect();
    // Words with no voice take the previous one (or the next, at the start).
    let mut last = people.iter().flatten().next().copied();
    for p in people.iter_mut() {
        match p {
            Some(v) => last = Some(*v),
            None => *p = last,
        }
    }
    let mut runs: Vec<(u32, Vec<TimedWord>)> = Vec::new();
    for (word, p) in words.iter().zip(people) {
        let p = p.unwrap_or(1);
        match runs.last_mut() {
            Some(run) if run.0 == p => run.1.push(word.clone()),
            _ => runs.push((p, vec![word.clone()])),
        }
    }
    // Smooth one-word runs into the previous run (the next one, at the start).
    let mut smoothed: Vec<(u32, Vec<TimedWord>)> = Vec::new();
    for run in runs {
        match smoothed.last_mut() {
            Some(prev) if run.1.len() < 2 || prev.0 == run.0 => prev.1.extend(run.1),
            _ => smoothed.push(run),
        }
    }
    if smoothed.len() > 1 && smoothed[0].1.len() < 2 {
        let first = smoothed.remove(0);
        let mut words = first.1;
        words.append(&mut smoothed[0].1);
        smoothed[0].1 = words;
    }
    smoothed
}

#[cfg(test)]
mod tests {
    use super::*;

    fn w(start: f64, text: &str) -> TimedWord {
        TimedWord::new(start, start + 0.3, text)
    }

    #[test]
    fn parses_sherpa_output_and_numbers_by_first_appearance() {
        let out = "Started\n\
            /x.wav\n\
            12.000 -- 15.500 speaker_00\n\
            0.318 -- 6.865 speaker_01 confidence=0.912\n\
            7.000 -- 11.000 speaker_00\n\
            Duration : 15.500 s\n\
            Elapsed seconds: 1.2 s\n";
        let segments = parse_sherpa(out);
        assert_eq!(segments.len(), 3);
        let turns = number(&segments);
        assert_eq!(turns[0].person, 1); // speaker_01 speaks first
        assert_eq!(turns[1].person, 2);
        assert_eq!(turns[2].person, 2);
        assert_eq!(people(&turns), 2);
    }

    #[test]
    fn word_goes_to_its_middle_or_the_nearest_turn_within_a_second() {
        let v = [
            VoiceTurn {
                start: 0.0,
                end: 5.0,
                person: 1,
            },
            VoiceTurn {
                start: 6.0,
                end: 9.0,
                person: 2,
            },
        ];
        assert_eq!(person_at(2.0, &v), Some(1));
        assert_eq!(person_at(5.4, &v), Some(1));
        assert_eq!(person_at(5.8, &v), Some(2));
        assert_eq!(person_at(10.5, &v), None);
    }

    #[test]
    fn splits_where_the_voice_changes_and_smooths_one_word_changes() {
        let v = [
            VoiceTurn {
                start: 0.0,
                end: 2.0,
                person: 1,
            },
            VoiceTurn {
                start: 2.0,
                end: 2.5,
                person: 2,
            },
            VoiceTurn {
                start: 2.5,
                end: 4.0,
                person: 1,
            },
            VoiceTurn {
                start: 4.0,
                end: 8.0,
                person: 2,
            },
        ];
        let words = [
            w(0.1, " um"),
            w(0.6, " dois"),
            w(2.1, " ruído"),
            w(3.0, " três"),
            w(4.2, " quatro"),
            w(5.0, " cinco"),
        ];
        let parts = split_by_voice(&words, &v);
        assert_eq!(parts.len(), 2);
        assert_eq!(parts[0].0, 1);
        assert_eq!(parts[0].1.len(), 4);
        assert_eq!(parts[1].0, 2);
        assert_eq!(parts[1].1.len(), 2);
    }

    #[test]
    fn a_lone_first_word_joins_the_next_run() {
        let v = [
            VoiceTurn {
                start: 0.0,
                end: 0.5,
                person: 2,
            },
            VoiceTurn {
                start: 0.5,
                end: 5.0,
                person: 1,
            },
        ];
        let parts = split_by_voice(&[w(0.0, " a"), w(1.0, " b"), w(2.0, " c")], &v);
        assert_eq!(parts.len(), 1);
        assert_eq!(parts[0].0, 1);
        assert_eq!(parts[0].1.len(), 3);
    }
}
