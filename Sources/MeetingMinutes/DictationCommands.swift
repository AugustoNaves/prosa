import Foundation

/// Voice commands said during a dictation, in Portuguese or English: line breaks, punctuation and
/// "delete last sentence". They are carried out on the final text of the dictation (live typing
/// types them as words, and the final correction puts the result in place).
///
/// The rule, so ordinary sentences stay as they are:
/// 1. A command is one of the phrases below, matched as whole words, ignoring case and accents,
///    with only spaces between its words.
/// 2. It is carried out only at a pause: at the start or end of the dictation, or right next to
///    punctuation the recognizer added (it punctuates where you pause), or right next to another
///    command ("ponto final nova linha": two commands in a row are never ordinary speech).
/// 3. It is never carried out when it is clearly a noun in the sentence: right after an article,
///    preposition or determiner ("a vírgula", "o ponto final", "uma nova linha", "dois pontos"
///    after "com", "the period", "a new line"), or right before "de", "do", "da", "dos", "das" or
///    "of" ("vírgula do contrato", "nova linha de crédito").
///
/// What a command does:
/// - punctuation ("vírgula", "ponto final", "ponto de interrogação", "dois pontos" and the English
///   ones) is attached to the word before it, replacing any punctuation the recognizer put there;
///   after "." and "?" the next word starts with a capital letter;
/// - "nova linha" / "new line" puts a line break, "novo parágrafo" / "new paragraph" a blank line;
///   a comma the recognizer put before them is dropped, and the next line starts with a capital;
/// - "apaga a última frase" / "delete last sentence" removes what was dictated before it back to
///   the previous ".", "?", "!" or line break (all of it, if there is none).
/// Punctuation the recognizer put around a command (because of the pause) is removed.
enum DictationCommands {
    enum Action: Equatable {
        case mark(String)
        case lineBreak
        case paragraph
        case deleteSentence
    }

    /// Setting (on by default): `defaults write … dictationVoiceCommands -bool NO` turns them off.
    static let settingKey = "dictationVoiceCommands"

    static var isEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            return defaults.object(forKey: settingKey) == nil ? true : defaults.bool(forKey: settingKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    /// The phrases, folded (no case, no accents).
    static let phrases: [(words: [String], action: Action)] = {
        let list: [(String, Action)] = [
            ("nova linha", .lineBreak), ("new line", .lineBreak),
            ("novo parágrafo", .paragraph), ("new paragraph", .paragraph),
            ("ponto final", .mark(".")), ("period", .mark(".")),
            ("vírgula", .mark(",")), ("comma", .mark(",")),
            ("ponto de interrogação", .mark("?")), ("question mark", .mark("?")),
            ("dois pontos", .mark(":")), ("colon", .mark(":")),
            ("apaga a última frase", .deleteSentence), ("apague a última frase", .deleteSentence),
            ("apagar a última frase", .deleteSentence), ("apaga última frase", .deleteSentence),
            ("delete last sentence", .deleteSentence), ("delete the last sentence", .deleteSentence),
        ]
        return list.map { (fold($0.0).split(separator: " ").map(String.init), $0.1) }
            .sorted { $0.words.count > $1.words.count }
    }()

    /// Words right before a command that show it is a noun in the sentence.
    static let nounBefore: Set<String> = [
        "a", "o", "as", "os", "um", "uma", "uns", "umas", "ao", "aos", "do", "da", "dos", "das",
        "no", "na", "nos", "nas", "pelo", "pela", "pelos", "pelas", "num", "numa", "este", "esta",
        "esse", "essa", "aquele", "aquela", "cada", "seu", "sua", "meu", "minha", "nosso", "nossa",
        "de", "em", "com", "sem", "por", "para", "outro", "outra", "mais", "menos",
        "the", "an", "this", "that", "these", "those", "each", "every", "my", "your", "our", "his",
        "her", "their", "its", "of", "per", "another", "one", "with", "without",
    ]

    /// Words right after a command that show it is a noun in the sentence.
    static let nounAfter: Set<String> = ["de", "do", "da", "dos", "das", "of"]

    /// Punctuation that marks a pause (the recognizer adds it where you pause).
    static let pauseMarks: Set<Character> = [".", ",", ";", ":", "!", "?", "…"]

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Carries out the commands in a dictated text. Returns the text unchanged when there are none.
    static func apply(to text: String) -> String {
        let (words, separators) = tokenize(text)
        let matches = findMatches(words: words, separators: separators)
        let fired = firing(matches, words: words, separators: separators)
        guard fired.contains(true) else { return text }

        var out = ""
        // What goes between the text so far and the next word: the recognizer's spacing and
        // punctuation, until a command decides otherwise.
        var pending = separators[0]
        var capitalizeNext = false
        var wordIndex = 0
        var matchIndex = 0
        while wordIndex < words.count {
            while matchIndex < matches.count && matches[matchIndex].start < wordIndex { matchIndex += 1 }
            if matchIndex < matches.count, matches[matchIndex].start == wordIndex, fired[matchIndex] {
                let match = matches[matchIndex]
                switch match.action {
                case let .mark(mark):
                    // Replaces the recognizer's punctuation (in `pending`) and any mark of a
                    // command just before (the last one said wins).
                    trimTrailing(&out) { $0 == " " || $0 == "\t" || pauseMarks.contains($0) }
                    out += mark
                    capitalizeNext = mark == "." || mark == "?"
                case .lineBreak, .paragraph:
                    let kept = pending.filter { pauseMarks.contains($0) && $0 != "," && $0 != ";" }
                    trimTrailing(&out) { $0 == " " || $0 == "\t" }
                    out += kept + (match.action == .paragraph ? "\n\n" : "\n")
                    capitalizeNext = true
                case .deleteSentence:
                    deleteLastSentence(&out)
                    capitalizeNext = out.isEmpty || out.last.map { "\n.?!…".contains($0) } == true
                }
                wordIndex = match.end
                // The recognizer's punctuation after a command is dropped; only a space stays.
                let atLineStart = out.isEmpty || out.last == "\n"
                pending = atLineStart || wordIndex >= words.count ? "" : " "
                continue
            }
            out += pending
            out += capitalizeNext ? capitalized(words[wordIndex]) : words[wordIndex]
            capitalizeNext = false
            pending = separators[wordIndex + 1]
            wordIndex += 1
        }
        out += pending
        return out
    }

    // MARK: - Pieces

    struct Match {
        let start: Int
        let end: Int
        let action: Action
    }

    /// Splits text into words (letters and digits, with ' ’ - inside a word) and what lies between
    /// them: separators[i] comes before words[i]; the last separator comes after the last word.
    static func tokenize(_ text: String) -> (words: [String], separators: [String]) {
        let characters = Array(text)
        var words: [String] = []
        var separators: [String] = []
        var current = ""
        var inWord = false
        func isWordCharacter(_ index: Int) -> Bool {
            let character = characters[index]
            if character.isLetter || character.isNumber { return true }
            guard "'’-".contains(character), index > 0, index + 1 < characters.count else { return false }
            let before = characters[index - 1], after = characters[index + 1]
            return (before.isLetter || before.isNumber) && (after.isLetter || after.isNumber)
        }
        for index in characters.indices {
            let wordCharacter = isWordCharacter(index)
            if wordCharacter != inWord {
                if inWord { words.append(current) } else { separators.append(current) }
                current = ""
                inWord = wordCharacter
            }
            current.append(characters[index])
        }
        if inWord {
            words.append(current)
            separators.append("")
        } else {
            separators.append(current)
        }
        return (words, separators)
    }

    /// Every phrase found, left to right, without overlaps (longer phrases first).
    static func findMatches(words: [String], separators: [String]) -> [Match] {
        let folded = words.map(fold)
        var matches: [Match] = []
        var index = 0
        while index < words.count {
            var found: Match?
            for phrase in phrases where index + phrase.words.count <= words.count {
                let count = phrase.words.count
                guard Array(folded[index..<index + count]) == phrase.words else { continue }
                // Only spaces between the words of a phrase.
                let inner = (index + 1..<index + count).allSatisfy { separators[$0].allSatisfy { $0 == " " } }
                guard inner else { continue }
                found = Match(start: index, end: index + count, action: phrase.action)
                break
            }
            if let found {
                matches.append(found)
                index = found.end
            } else {
                index += 1
            }
        }
        return matches
    }

    /// Which matches are commands (see the rule at the top).
    static func firing(_ matches: [Match], words: [String], separators: [String]) -> [Bool] {
        func isPause(_ separator: String) -> Bool {
            separator.contains { pauseMarks.contains($0) || $0.isNewline }
        }
        let blocked = matches.map { match -> Bool in
            if match.start > 0, !isPause(separators[match.start]), nounBefore.contains(fold(words[match.start - 1])) { return true }
            if match.end < words.count, !isPause(separators[match.end]), nounAfter.contains(fold(words[match.end])) { return true }
            return false
        }
        return matches.indices.map { index -> Bool in
            let match = matches[index]
            guard !blocked[index] else { return false }
            let pauseBefore = match.start == 0 || isPause(separators[match.start])
            let pauseAfter = match.end == words.count || isPause(separators[match.end])
            // Two commands in a row ("ponto final nova linha") are never ordinary speech.
            let commandBefore = index > 0 && !blocked[index - 1] && matches[index - 1].end == match.start
            let commandAfter = index + 1 < matches.count && !blocked[index + 1] && matches[index + 1].start == match.end
            return pauseBefore || pauseAfter || commandBefore || commandAfter
        }
    }

    /// Removes the last sentence of `text`: back to the previous ".", "?", "!", "…" or line break.
    static func deleteLastSentence(_ text: inout String) {
        trimTrailing(&text) { $0.isWhitespace || $0.isNewline }
        trimTrailing(&text) { pauseMarks.contains($0) }
        if let end = text.lastIndex(where: { "\n.?!…".contains($0) }) {
            text = String(text[...end])
            trimTrailing(&text) { $0 == " " || $0 == "\t" }
        } else {
            text = ""
        }
    }

    static func trimTrailing(_ text: inout String, while condition: (Character) -> Bool) {
        while let last = text.last, condition(last) { text.removeLast() }
    }

    static func capitalized(_ word: String) -> String {
        guard let first = word.first, first.isLowercase else { return word }
        return first.uppercased() + word.dropFirst()
    }
}
