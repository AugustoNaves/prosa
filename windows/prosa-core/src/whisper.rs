//! Reads what whisper-cli writes with `-oj -ml 1 -sow` (one segment per word, with its time)
//! and turns it into timed words, without the marks Whisper writes for non-speech
//! ("[Música]", "(risos)", "♪"). Section 5.2 of the Windows specification: keep the marks while
//! decoding (no `-sns`) and filter them in the text.

use crate::transcript::{Phrase, TimedWord};
use serde::Deserialize;

#[derive(Deserialize)]
struct Output {
    transcription: Vec<Segment>,
}

#[derive(Deserialize)]
struct Segment {
    offsets: Offsets,
    text: String,
}

#[derive(Deserialize)]
struct Offsets {
    from: i64,
    to: i64,
}

/// Parses the JSON file. Whisper may cut a multi-byte character between two tokens, so invalid
/// UTF-8 is replaced instead of failing.
pub fn parse(bytes: &[u8]) -> Result<Phrase, String> {
    let text = String::from_utf8_lossy(bytes);
    let output: Output = serde_json::from_str(&text).map_err(|e| format!("whisper JSON: {e}"))?;
    let mut words = Vec::new();
    let mut depth = 0i32;
    for segment in output.transcription {
        let raw = segment.text.replace('\u{FFFD}', "");
        let mut kept = String::new();
        for c in raw.chars() {
            match c {
                '[' | '(' => depth += 1,
                ']' | ')' => depth = (depth - 1).max(0),
                '♪' | '♫' | '*' => {}
                _ if depth == 0 => kept.push(c),
                _ => {}
            }
        }
        if !kept.chars().any(|c| c.is_alphanumeric()) {
            continue;
        }
        // Keep the leading space whisper puts before each word, so the words join naturally.
        let text = if kept.starts_with(' ') {
            kept.trim_end().to_string()
        } else {
            format!(" {}", kept.trim())
        };
        words.push(TimedWord::new(
            segment.offsets.from as f64 / 1000.0,
            segment.offsets.to as f64 / 1000.0,
            &text,
        ));
    }
    Ok(Phrase { words })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_without_marks() {
        let json = r#"{"result":{"language":"pt"},"transcription":[
            {"timestamps":{"from":"00:00:00,000","to":"00:00:01,000"},"offsets":{"from":0,"to":1000},"text":" [Música]"},
            {"offsets":{"from":1000,"to":1400},"text":" Bom"},
            {"offsets":{"from":1400,"to":1900},"text":" dia,"},
            {"offsets":{"from":1900,"to":2100},"text":" (risos"},
            {"offsets":{"from":2100,"to":2300},"text":" altos)"},
            {"offsets":{"from":2300,"to":2800},"text":" pessoal."},
            {"offsets":{"from":2800,"to":3000},"text":" ♪"}
        ]}"#;
        let phrase = parse(json.as_bytes()).unwrap();
        let text: String = phrase.words.iter().map(|w| w.text.as_str()).collect();
        assert_eq!(text, " Bom dia, pessoal.");
        assert_eq!(phrase.words[0].start, 1.0);
        assert_eq!(phrase.words[2].end, 2.8);
    }
}
