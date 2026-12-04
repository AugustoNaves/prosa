//! Text comparison that ignores case and accents, like Foundation's
//! `.caseInsensitive, .diacriticInsensitive` options on the Mac.

use unicode_normalization::char::is_combining_mark;
use unicode_normalization::UnicodeNormalization;

/// One character folded: no accents, lower case. May be empty (a lone combining mark) or longer.
pub fn fold_char(c: char) -> String {
    c.to_string()
        .nfd()
        .filter(|c| !is_combining_mark(*c))
        .flat_map(|c| c.to_lowercase())
        .collect()
}

/// The whole text folded: no accents, lower case.
pub fn fold(text: &str) -> String {
    text.chars().map(fold_char).collect()
}

/// Folded, and only letters and digits (the key used to compare words across the two tracks).
pub fn normalize(text: &str) -> String {
    fold(text).chars().filter(|c| c.is_alphanumeric()).collect()
}

/// Comparison key for glossary items: folded and trimmed.
pub fn key(text: &str) -> String {
    fold(text.trim())
}

/// Collapses every run of whitespace (newlines included) into one space and trims.
pub fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folds_accents_and_case() {
        assert_eq!(fold("Ação É"), "acao e");
        assert_eq!(normalize("Você,"), "voce");
        assert_eq!(normalize("12%"), "12");
    }
}
