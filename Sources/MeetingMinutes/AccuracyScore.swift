import Foundation

/// The accuracy "gold standard": the person corrects a few minutes of a real transcript by hand,
/// and every change to Prosa is then measured against it.
///
///   MeetingMinutes --excerpt <minutes.md> --from 10:00 --to 15:00 > reference.md
///   (fix the words and the speaker names in reference.md, in any text editor)
///   MeetingMinutes --score <minutes.md> reference.md
///
/// The reference keeps the transcript's own line format (`**[00:10:02] [Ana]:** text`); plain
/// `Ana: text` lines also work. Only the time range the reference covers is compared.
enum AccuracyScore {
    struct Result {
        let referenceWords: Int
        let substitutions: Int
        let deletions: Int
        let insertions: Int
        /// Words matched in both, and how many of those have the same speaker.
        let alignedWords: Int
        let sameSpeaker: Int

        var wordErrorRate: Double { referenceWords == 0 ? 0 : Double(substitutions + deletions + insertions) / Double(referenceWords) }
        var speakerAccuracy: Double { alignedWords == 0 ? 0 : Double(sameSpeaker) / Double(alignedWords) }
    }

    struct Word {
        let text: String
        let speaker: String
    }

    /// The transcript lines between two times, in the transcript's own format.
    static func excerpt(of minutes: String, from: Int, to: Int) -> String {
        transcriptPart(of: minutes).components(separatedBy: "\n").filter { line in
            guard let time = MeetingAlerts.transcriptLines(line).first?.time else { return false }
            return time >= from && time < to
        }.joined(separator: "\n\n")
    }

    static func score(minutes: String, reference: String) -> Result {
        let referenceLines = lines(in: reference)
        let times = referenceLines.compactMap(\.time)
        let candidate = MeetingAlerts.transcriptLines(transcriptPart(of: minutes)).filter { line in
            guard let first = times.min(), let last = times.max() else { return true }
            // The reference's range, plus the length of its last line (lines carry a start time only).
            return line.time >= first && line.time <= last + 30
        }
        let hypothesis = candidate.flatMap { line in TranscriptBuilder.normalizedWords(line.text).map { Word(text: $0, speaker: line.speaker) } }
        let truth = referenceLines.flatMap { line in TranscriptBuilder.normalizedWords(line.text).map { Word(text: $0, speaker: line.speaker) } }
        return align(reference: truth, hypothesis: hypothesis)
    }

    /// Word-level edit distance, keeping the alignment to compare speakers on matching words.
    static func align(reference: [Word], hypothesis: [Word]) -> Result {
        let n = reference.count, m = hypothesis.count
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { cost[i][0] = i }
        for j in 0...m { cost[0][j] = j }
        if n > 0, m > 0 {
            for i in 1...n {
                for j in 1...m {
                    let same = reference[i - 1].text == hypothesis[j - 1].text ? 0 : 1
                    cost[i][j] = min(cost[i - 1][j - 1] + same, cost[i - 1][j] + 1, cost[i][j - 1] + 1)
                }
            }
        }
        var i = n, j = m, subs = 0, dels = 0, ins = 0, aligned = 0, sameSpeaker = 0
        while i > 0 || j > 0 {
            if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + (reference[i - 1].text == hypothesis[j - 1].text ? 0 : 1) {
                if reference[i - 1].text == hypothesis[j - 1].text {
                    aligned += 1
                    if sameName(reference[i - 1].speaker, hypothesis[j - 1].speaker) { sameSpeaker += 1 }
                } else {
                    subs += 1
                }
                i -= 1; j -= 1
            } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                dels += 1; i -= 1
            } else {
                ins += 1; j -= 1
            }
        }
        return Result(referenceWords: n, substitutions: subs, deletions: dels, insertions: ins, alignedWords: aligned, sameSpeaker: sameSpeaker)
    }

    static func sameName(_ a: String, _ b: String) -> Bool {
        TranscriptBuilder.normalizedWords(a) == TranscriptBuilder.normalizedWords(b)
    }

    /// Lines of a reference file: the transcript format, or "Name: text".
    static func lines(in text: String) -> [(time: Int?, speaker: String, text: String)] {
        text.components(separatedBy: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if let parsed = MeetingAlerts.transcriptLines(line).first { return (parsed.time, parsed.speaker, parsed.text) }
            if let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= 40 {
                return (nil, String(line[..<colon]).trimmingCharacters(in: .whitespaces), String(line[line.index(after: colon)...]))
            }
            return (nil, "", line)
        }
    }

    static func transcriptPart(of minutes: String) -> String {
        guard let divider = minutes.range(of: "\n---\n") else { return minutes }
        return String(minutes[divider.upperBound...])
    }

    static func report(_ result: Result) -> String {
        """
        Reference words: \(result.referenceWords)
        Word error rate: \(String(format: "%.1f%%", result.wordErrorRate * 100)) (\(result.substitutions) wrong, \(result.deletions) missing, \(result.insertions) extra)
        Right speaker: \(String(format: "%.1f%%", result.speakerAccuracy * 100)) of \(result.alignedWords) matching words
        """
    }
}
