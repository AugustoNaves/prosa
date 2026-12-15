import Foundation

enum Speaker: Equatable {
    case you
    case meeting
    /// One person in the meeting track, told apart by voice (numbered from 1 in order of appearance).
    case person(Int)

    func label(_ strings: MinutesStrings) -> String {
        switch self {
        case .you: return strings.you
        case .meeting: return strings.meeting
        case let .person(number): return String(format: strings.person, number)
        }
    }
}

/// A stretch of the meeting track spoken by one voice, from voice separation.
struct VoiceTurn {
    let start: Double
    let end: Double
    /// Numbered from 1 in order of first appearance.
    let person: Int
}

struct TranscriptLine {
    var start: Double
    var end: Double
    let speaker: Speaker
    var text: String
}

/// The voices in the microphone track, and which of them are also in the meeting track.
struct RoomVoices {
    let turns: [VoiceTurn]
    /// Microphone person → meeting person.
    let matches: [Int: Int]
}

/// Builds the final transcript from the two tracks:
/// - [You]: what came from the microphone;
/// - [Meeting]: what came from the system audio.
///
/// It also removes "echo": on speakers instead of headphones, the microphone also picks up
/// the other people. Their speech is already (cleanly) in the system track, so stretches of the
/// microphone track that repeat, at the same moment, the words of the system track are dropped.
enum TranscriptBuilder {
    /// Time window (s) in which a microphone word counts as an echo of the system track.
    static let echoWindow: Double = 1.2
    /// Runs of at least this many repeated words in a row count as echo.
    static let echoMinRun = 3
    /// If this share of a microphone sentence is echo, the whole sentence is dropped.
    static let echoSentenceRatio = 0.6

    /// - Parameter room: microphone voices that are also in the system track; their repeated words go.
    /// - Parameter voices: who spoke when in the system track (voice separation). With two or more
    ///   people, its lines are split by person ("[Person 1]", "[Person 2]") instead of "[Meeting]".
    static func build(micPhrases: [Phrase], systemPhrases: [Phrase], voices: [VoiceTurn] = [], room: RoomVoices? = nil) -> [TranscriptLine] {
        let systemWords = systemPhrases.flatMap(\.words).sorted { $0.start < $1.start }
        let micSentences = removeEcho(from: sentences(from: micPhrases), systemWords: systemWords)
        let systemSentences = sentences(from: systemPhrases)
        let people = Set(voices.map(\.person)).count

        var lines: [TranscriptLine]
        if let room, !room.matches.isEmpty {
            lines = micSentences.flatMap { withoutRoomRepeats($0, room: room, voices: voices) }
                .compactMap { part in makeLine(part.words, speaker: part.person.map { people >= 2 ? .person($0) : .meeting } ?? .you) }
        } else {
            lines = micSentences.compactMap { makeLine($0, speaker: .you) }
        }
        if people >= 2 {
            lines += systemSentences.flatMap { splitByVoice($0, voices: voices) }
                .compactMap { makeLine($0.words, speaker: .person($0.person)) }
        } else {
            lines += systemSentences.compactMap { makeLine($0, speaker: .meeting) }
        }
        lines.sort { $0.start < $1.start }

        return mergeSameSpeaker(joinSplitFragments(mergeSameSpeaker(lines)))
    }

    /// Merges consecutive lines of the same speaker, so a sentence split by a short pause reads as one.
    static func mergeSameSpeaker(_ lines: [TranscriptLine]) -> [TranscriptLine] {
        var merged: [TranscriptLine] = []
        for line in lines {
            if var last = merged.last,
               last.speaker == line.speaker,
               line.start - last.end < sameSpeakerGap,
               last.text.count + line.text.count < 700 {
                last.text += " " + line.text
                last.end = max(last.end, line.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(line)
            }
        }
        return merged
    }

    /// Lines of the same speaker closer than this (s) are one line.
    static let sameSpeakerGap: Double = 4.0
    /// A fragment this close (s) to the lines around it belongs to them.
    static let fragmentGap: Double = 1.5

    /// Short replies that are real turns even when someone else talks right before and after.
    static let interjections: Set<String> = [
        "sim", "nao", "ta", "beleza", "perfeito", "ok", "okay", "isso", "exato", "exatamente", "entendi", "certo",
        "claro", "combinado", "otimo", "boa", "show", "top", "legal", "uhum", "aham", "hum", "e", "ne", "pois", "verdade",
        "obrigado", "obrigada", "valeu", "tchau", "oi", "ola", "bom", "dia", "tarde", "noite", "sei", "concordo",
        "yes", "no", "right", "sure", "exactly", "thanks", "great", "yeah", "yep", "nope", "si", "vale",
    ]

    /// A one- or two-word line between two lines of one other speaker, with almost no gap, is
    /// usually a piece of that speaker's sentence that the voice separation cut off ("do
    /// relatório", "pra você"). It goes back into that sentence. Real interjections ("beleza",
    /// "sim") stay where they are.
    static func joinSplitFragments(_ lines: [TranscriptLine]) -> [TranscriptLine] {
        var output: [TranscriptLine] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let words = normalizedWords(line.text)
            if let previous = output.last, index + 1 < lines.count {
                let next = lines[index + 1]
                if (1...2).contains(words.count),
                   !words.allSatisfy({ interjections.contains($0) }),
                   previous.speaker == next.speaker, previous.speaker != line.speaker,
                   line.start - previous.end <= fragmentGap, next.start - line.end <= fragmentGap {
                    var joined = previous
                    joined.text += " " + line.text + " " + next.text
                    joined.end = max(previous.end, next.end)
                    output[output.count - 1] = joined
                    index += 2
                    continue
                }
            }
            output.append(line)
            index += 1
        }
        return output
    }

    /// Lowercase words without accents or punctuation, for comparing what was said.
    static func normalizedWords(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Number of words in the transcript.
    static func wordCount(_ lines: [TranscriptLine]) -> Int {
        lines.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    static func markdown(_ lines: [TranscriptLine], strings: MinutesStrings) -> String {
        lines.map { "**[\(Formatting.clock($0.start))] [\($0.speaker.label(strings))]:** \($0.text)" }
            .joined(separator: "\n\n")
    }

    // MARK: - Sentences

    /// Splits into sentences at punctuation or long pauses.
    static func sentences(from phrases: [Phrase], maxPause: Double = 1.5) -> [[TimedWord]] {
        var output: [[TimedWord]] = []
        for phrase in phrases {
            var current: [TimedWord] = []
            for word in phrase.words {
                if let last = current.last, word.start - last.end > maxPause {
                    output.append(current)
                    current = []
                }
                current.append(word)
                let trimmed = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let lastChar = trimmed.last, ".?!…。？！".contains(lastChar) {
                    output.append(current)
                    current = []
                }
            }
            if !current.isEmpty { output.append(current) }
        }
        return output
    }

    // MARK: - Voices

    /// Splits a sentence of the meeting track where the voice changes. Each word goes to the
    /// voice speaking at its middle (or the nearest one within a second); a change shorter than
    /// two words is treated as noise in the voice separation and smoothed over.
    static func splitByVoice(_ words: [TimedWord], voices: [VoiceTurn]) -> [(person: Int, words: [TimedWord])] {
        guard !words.isEmpty else { return [] }
        var people: [Int?] = words.map { person(at: ($0.start + $0.end) / 2, in: voices) }
        // Words with no voice take the previous one (or the next, at the start).
        var last = people.compactMap { $0 }.first
        for i in people.indices {
            if let p = people[i] { last = p } else { people[i] = last }
        }
        var runs: [(person: Int, words: [TimedWord])] = []
        for (word, p) in zip(words, people) {
            let p = p ?? 1
            if let r = runs.last, r.person == p { runs[runs.count - 1].words.append(word) } else { runs.append((p, [word])) }
        }
        // Smooth one-word runs into the previous run (the next one, at the start).
        var smoothed: [(person: Int, words: [TimedWord])] = []
        for run in runs {
            if !smoothed.isEmpty, run.words.count < 2 || smoothed[smoothed.count - 1].person == run.person {
                smoothed[smoothed.count - 1].words += run.words
            } else {
                smoothed.append(run)
            }
        }
        if smoothed.count > 1, smoothed[0].words.count < 2 {
            smoothed[1].words.insert(contentsOf: smoothed[0].words, at: 0)
            smoothed.removeFirst()
        }
        return smoothed
    }

    /// Drops from a microphone sentence what a person heard in the meeting track was saying there
    /// at that moment. What that person said only into the microphone (the call missed it) stays,
    /// under their own label; voices that are not in the meeting track stay as yours (person nil).
    static func withoutRoomRepeats(_ words: [TimedWord], room: RoomVoices, voices: [VoiceTurn]) -> [(person: Int?, words: [TimedWord])] {
        var parts: [(person: Int?, words: [TimedWord])] = []
        for run in splitByVoice(words, voices: room.turns) {
            guard let person = room.matches[run.person] else {
                parts.append((nil, run.words))
                continue
            }
            let theirs = voices.filter { $0.person == person }
            let kept = run.words.filter { word in
                let time = (word.start + word.end) / 2
                return !theirs.contains { $0.start - roomMargin <= time && time <= $0.end + roomMargin }
            }
            if kept.filter({ !normalize($0.text).isEmpty }).count >= 3 { parts.append((person, kept)) }
        }
        return parts
    }

    /// How far (s) from that person's turn in the meeting track a word still counts as the same speech.
    static let roomMargin: Double = 0.7

    static func person(at time: Double, in voices: [VoiceTurn]) -> Int? {
        if let inside = voices.filter({ $0.start <= time && time <= $0.end }).min(by: { ($0.end - $0.start) < ($1.end - $1.start) }) {
            return inside.person
        }
        let near = voices.map { (turn: $0, gap: min(abs($0.start - time), abs($0.end - time))) }.min { $0.gap < $1.gap }
        return near.flatMap { $0.gap <= 1.0 ? $0.turn.person : nil }
    }

    private static func makeLine(_ words: [TimedWord], speaker: Speaker) -> TranscriptLine? {
        guard let first = words.first, let last = words.last else { return nil }
        let text = words.map(\.text).joined()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return TranscriptLine(start: first.start, end: last.end, speaker: speaker, text: text)
    }

    // MARK: - Echo

    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func removeEcho(from micSentences: [[TimedWord]], systemWords: [TimedWord]) -> [[TimedWord]] {
        guard !systemWords.isEmpty else { return micSentences }
        let system = systemWords.map { (start: $0.start, end: $0.end, token: normalize($0.text)) }
        let starts = system.map(\.start)

        func firstIndex(atOrAfter time: Double) -> Int {
            var low = 0, high = starts.count
            while low < high {
                let mid = (low + high) / 2
                if starts[mid] < time { low = mid + 1 } else { high = mid }
            }
            return low
        }

        func isEcho(_ word: TimedWord, token: String) -> Bool {
            guard !token.isEmpty else { return false }
            var index = firstIndex(atOrAfter: word.start - echoWindow - 5)
            while index < system.count, system[index].start <= word.end + echoWindow {
                let candidate = system[index]
                if candidate.end >= word.start - echoWindow, candidate.token == token { return true }
                index += 1
            }
            return false
        }

        func overlapsSystemSpeech(start: Double, end: Double) -> Bool {
            var index = firstIndex(atOrAfter: start - 5)
            while index < system.count, system[index].start < end {
                if system[index].end > start, !system[index].token.isEmpty { return true }
                index += 1
            }
            return false
        }

        // No other speech of yours within 1.5 s before or after
        // (e.g. "Perfect." followed by the rest of your sentence is not isolated).
        let micWords = micSentences.flatMap { $0 }.sorted { $0.start < $1.start }
        func isIsolated(start: Double, end: Double) -> Bool {
            !micWords.contains { word in
                (word.end <= start && start - word.end < 1.5) || (word.start >= end && word.start - end < 1.5)
            }
        }

        var result: [[TimedWord]] = []
        for sentence in micSentences {
            let tokens = sentence.map { normalize($0.text) }
            let flags = zip(sentence, tokens).map { isEcho($0.0, token: $0.1) }
            let realIndices = tokens.indices.filter { !tokens[$0].isEmpty }
            let totalTokens = realIndices.count
            guard totalTokens > 0 else { continue }
            let echoed = realIndices.filter { flags[$0] }.count

            // Short sentences (1–2 words) go if they are echo, or if they are isolated and land on
            // top of someone else's speech. That is almost always sound leaking from the headphones
            // or speakers into the microphone, recognized as a stray word. A "yes" said after a
            // question, while nobody else is talking, stays.
            if totalTokens <= 2 {
                if echoed == totalTokens { continue }
                if let first = sentence.first, let last = sentence.last,
                   isIsolated(start: first.start, end: last.end),
                   overlapsSystemSpeech(start: first.start, end: last.end) { continue }
                result.append(sentence)
                continue
            }
            // A sentence mostly repeated from the system track is echo.
            if Double(echoed) / Double(totalTokens) >= echoSentenceRatio { continue }

            // Remove only repeated runs (you talking over an echo).
            var remove = [Bool](repeating: false, count: sentence.count)
            var position = 0
            while position < realIndices.count {
                guard flags[realIndices[position]] else { position += 1; continue }
                var end = position
                while end < realIndices.count, flags[realIndices[end]] { end += 1 }
                if end - position >= echoMinRun {
                    for k in realIndices[position]...realIndices[end - 1] { remove[k] = true }
                }
                position = end
            }
            let kept = sentence.indices.filter { !remove[$0] }.map { sentence[$0] }
            let keptTokens = kept.filter { !normalize($0.text).isEmpty }.count
            if keptTokens >= 2 { result.append(kept) }
        }
        return result
    }
}
