//! The same `Glossary.md` the Mac uses (Glossary.swift), read from the minutes folder.
//! Version 0.1 only reads it: corrections are applied to the transcript and the terms go in the
//! AI prompt. With `-mc 0` Whisper ignores a prompt, so names are fixed afterwards, like the Mac does.

use crate::text::{fold_char, key};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Correction {
    pub heard: String,
    pub correct: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Glossary {
    pub terms: Vec<String>,
    pub corrections: Vec<Correction>,
}

pub const MAX_TERMS: usize = 400;
pub const MAX_CORRECTIONS: usize = 400;

impl Glossary {
    pub fn is_empty(&self) -> bool {
        self.terms.is_empty() && self.corrections.is_empty()
    }

    /// Reads the "Terms" and "Corrections" sections ("Termos" / "Correções" also work).
    /// Each item is a "- " line; a correction is "- heard → correct" (or "->").
    pub fn parse(text: &str) -> Glossary {
        #[derive(PartialEq)]
        enum Section {
            Other,
            Terms,
            Corrections,
        }
        let mut glossary = Glossary::default();
        let mut section = Section::Other;
        for raw in text.lines() {
            let line = raw.trim();
            if line.starts_with('#') {
                let heading = key(line);
                section = if heading.contains("correc") {
                    Section::Corrections
                } else if heading.contains("term") {
                    Section::Terms
                } else {
                    Section::Other
                };
                continue;
            }
            let Some(item) = line.strip_prefix("- ").or_else(|| line.strip_prefix("* ")) else {
                continue;
            };
            let item = item.trim();
            match section {
                Section::Terms => {
                    glossary.add_term(item);
                }
                Section::Corrections => {
                    let split = item.split_once('→').or_else(|| item.split_once("->"));
                    if let Some((heard, correct)) = split {
                        glossary.add_correction(heard, correct);
                    }
                }
                Section::Other => {}
            }
        }
        glossary
    }

    pub fn add_term(&mut self, raw: &str) -> bool {
        let term = raw.trim();
        let n = term.chars().count();
        if !(2..=60).contains(&n) || self.terms.len() >= MAX_TERMS || self.terms.iter().any(|t| key(t) == key(term)) {
            return false;
        }
        self.terms.push(term.to_string());
        true
    }

    pub fn add_correction(&mut self, heard: &str, correct: &str) -> bool {
        let (heard, correct) = (heard.trim(), correct.trim());
        let (h, c) = (heard.chars().count(), correct.chars().count());
        if !(3..=80).contains(&h)
            || c == 0
            || c > 80
            || key(heard) == key(correct)
            || self.corrections.len() >= MAX_CORRECTIONS
            || self.corrections.iter().any(|x| key(&x.heard) == key(heard))
        {
            return false;
        }
        self.corrections.push(Correction {
            heard: heard.to_string(),
            correct: correct.to_string(),
        });
        true
    }

    /// Applies the corrections (whole words only, ignoring case and accents), then restores the
    /// exact spelling of terms written in an unusual way ("github" → "GitHub", "nasa" → "NASA").
    /// Ordinary capitalized words ("Monday", "Anna") are left alone: they may be common words too.
    pub fn apply(&self, text: &str) -> String {
        let mut result = text.to_string();
        let mut corrections: Vec<&Correction> = self.corrections.iter().collect();
        corrections.sort_by_key(|c| std::cmp::Reverse(c.heard.chars().count()));
        for c in corrections {
            result = replace_whole_words(&result, &c.heard, &c.correct);
        }
        for term in self.terms.iter().filter(|t| has_distinct_spelling(t)) {
            result = replace_whole_words(&result, term, term);
        }
        result
    }
}

/// True for "GitHub", "NASA", "TypeScript", "K8s", "iPhone"; false for "Anna" or "Monday".
pub fn has_distinct_spelling(term: &str) -> bool {
    let letters: Vec<char> = term.chars().filter(|c| c.is_alphabetic()).collect();
    if letters.len() < 2 {
        return false;
    }
    if term.chars().any(|c| !c.is_alphabetic() && !c.is_whitespace()) {
        return true;
    }
    if letters[1..].iter().any(|c| c.is_uppercase()) {
        return true;
    }
    letters[0].is_lowercase() && letters.iter().any(|c| c.is_uppercase())
}

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric()
}

/// Replaces every whole-word occurrence of `phrase` (ignoring case and accents).
pub fn replace_whole_words(text: &str, phrase: &str, replacement: &str) -> String {
    let needle: Vec<char> = phrase
        .chars()
        .flat_map(|c| fold_char(c).chars().collect::<Vec<_>>())
        .collect();
    if needle.is_empty() {
        return text.to_string();
    }
    let mut chars: Vec<char> = text.chars().collect();
    let replacement_chars: Vec<char> = replacement.chars().collect();
    let mut offset = 0usize;
    loop {
        // Folded text from `offset`, each folded char pointing back to its original char.
        let mut folded: Vec<(char, usize)> = Vec::new();
        for (i, c) in chars.iter().enumerate().skip(offset) {
            for f in fold_char(*c).chars() {
                folded.push((f, i));
            }
        }
        let found = folded
            .windows(needle.len())
            .position(|w| w.iter().map(|x| x.0).eq(needle.iter().copied()));
        let Some(pos) = found else { break };
        let start = folded[pos].1;
        let end = folded[pos + needle.len() - 1].1 + 1;
        let starts_word = start == 0 || !is_word_char(chars[start - 1]);
        let ends_word = end == chars.len() || !is_word_char(chars[end]);
        if starts_word && ends_word {
            chars.splice(start..end, replacement_chars.iter().copied());
            offset = start + replacement_chars.len();
        } else {
            offset = start + 1;
        }
        if offset >= chars.len() {
            break;
        }
    }
    chars.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str =
        "# Glossary\n\n## Terms\n- GitHub\n- Ana\n- Acme Labs\n\n## Correções\n- acne labs → Acme Labs\n- give hub -> GitHub\n";

    #[test]
    fn parses_both_sections() {
        let g = Glossary::parse(SAMPLE);
        assert_eq!(g.terms, vec!["GitHub", "Ana", "Acme Labs"]);
        assert_eq!(g.corrections.len(), 2);
        assert_eq!(g.corrections[1].correct, "GitHub");
    }

    #[test]
    fn applies_whole_words_ignoring_case_and_accents() {
        let g = Glossary::parse(SAMPLE);
        assert_eq!(
            g.apply("Falei com a Acne Labs no github hoje."),
            "Falei com a Acme Labs no GitHub hoje."
        );
        assert_eq!(g.apply("Give hub, githubber, ana"), "GitHub, githubber, ana");
        assert_eq!(replace_whole_words("Reunião com reuniao", "reuniao", "X"), "X com X");
    }

    #[test]
    fn distinct_spelling() {
        assert!(has_distinct_spelling("GitHub"));
        assert!(has_distinct_spelling("NASA"));
        assert!(has_distinct_spelling("K8s"));
        assert!(!has_distinct_spelling("Anna"));
    }
}
