import Foundation

/// Checks a finished meeting for things worth a second look, shown at the top of the minutes
/// ("> **Warning:** …") and written to the log. Each check is cheap and works on the final text.
enum MeetingAlerts {
    struct Input {
        let transcript: String
        let minutes: Minutes?
        let strings: MinutesStrings
        let micPeak: Float?
        let systemPeak: Float?
        /// Seconds the Mac slept while this meeting was being processed.
        let sleptWhileProcessing: Double
        /// Seconds of real work (sleep left out).
        let processingSeconds: Double
    }

    static func check(_ input: Input) -> [String] {
        let pt = input.strings.you == "Você"
        var alerts: [String] = []
        let lines = transcriptLines(input.transcript)

        // Voices nobody could name.
        let personPrefix = input.strings.person.components(separatedBy: "%d").first ?? "Person "
        let unnamed = Dictionary(grouping: lines.filter { $0.speaker.hasPrefix(personPrefix) }, by: \.speaker)
            .filter { $0.value.count >= 3 }
            .sorted { $0.key < $1.key }
        if !unnamed.isEmpty {
            let list = unnamed.map { "\($0.key) (\($0.value.count))" }.joined(separator: ", ")
            alerts.append(pt
                ? "Vozes sem nome: \(list). Confira quem são antes de compartilhar a ata."
                : "Voices without a name: \(list). Check who they are before sharing the minutes.")
        }

        // Tasks nobody owns.
        if let minutes = input.minutes {
            let orphan = minutes.actionItems.filter {
                let owner = $0.owner.trimmingCharacters(in: .whitespaces)
                return owner.isEmpty || owner == input.strings.toBeDefined
            }.count
            if orphan > 0 {
                alerts.append(pt
                    ? "\(orphan) tarefa(s) sem responsável."
                    : "\(orphan) task(s) without an owner.")
            }
            let youOwned = minutes.actionItems.filter { $0.owner.trimmingCharacters(in: .whitespaces) == input.strings.you }.count
            if youOwned > 0 {
                alerts.append(pt
                    ? "\(youOwned) tarefa(s) com responsável “\(input.strings.you)”: confira se são mesmo suas."
                    : "\(youOwned) task(s) owned by “\(input.strings.you)”: check they are really yours.")
            }
        }

        // [You] lines that repeat what someone else said at the same moment.
        let youLines = lines.filter { $0.speaker == input.strings.you }
        if youLines.count >= 10 {
            let others = lines.filter { $0.speaker != input.strings.you }
            let repeats = youLines.filter { line in
                let words = TranscriptBuilder.normalizedWords(line.text)
                guard words.count >= 3 else { return false }
                let near = Set(others.filter { $0.time >= line.time - 8 && $0.time <= line.time + 3 }.flatMap { TranscriptBuilder.normalizedWords($0.text) })
                return Double(words.filter { near.contains($0) }.count) / Double(words.count) >= 0.6
            }.count
            if repeats >= 5, Double(repeats) / Double(youLines.count) >= 0.15 {
                alerts.append(pt
                    ? "\(repeats) de \(youLines.count) falas [\(input.strings.you)] parecem repetir outra pessoa (microfone ouvindo a sala ou o alto-falante)."
                    : "\(repeats) of \(youLines.count) [\(input.strings.you)] lines seem to repeat someone else (the microphone hearing the room or the speakers).")
            }
        }

        // Very quiet audio: the recognizer misses words well before it fails completely.
        let quiet = [(input.micPeak, pt ? "seu microfone" : "your microphone"), (input.systemPeak, pt ? "o áudio da chamada" : "the call audio")]
            .compactMap { peak, name -> String? in
                guard let peak, peak > 0, peak < 0.02 else { return nil }
                return name
            }
        if !quiet.isEmpty {
            alerts.append(pt
                ? "Áudio muito baixo em \(quiet.joined(separator: " e ")): a transcrição pode ter perdido palavras."
                : "Very quiet audio in \(quiet.joined(separator: " and ")): the transcript may have missed words.")
        }

        // The Mac slept in the middle (lid closed): the wait was the sleep, not the work.
        if input.sleptWhileProcessing >= 60 {
            let slept = Formatting.elapsed(input.sleptWhileProcessing)
            let worked = Formatting.elapsed(input.processingSeconds)
            alerts.append(pt
                ? "O Mac dormiu \(slept) durante o processamento (tampa fechada?). O trabalho em si levou \(worked)."
                : "The Mac slept \(slept) while processing (lid closed?). The work itself took \(worked).")
        }
        return alerts
    }

    /// True for a warning these checks wrote (they are made again on every regeneration).
    static func isCheck(_ warning: String) -> Bool {
        ["Vozes sem nome", "Voices without a name", "tarefa(s) sem", "task(s) without", "tarefa(s) com responsável", "task(s) owned by",
         "parecem repetir", "seem to repeat", "Áudio muito baixo", "Very quiet audio", "O Mac dormiu", "The Mac slept",
         "Nomes sugeridos pela biblioteca", "Names suggested by the voice library"]
            .contains { warning.contains($0) }
    }

    struct Line {
        let time: Int
        let speaker: String
        let text: String
    }

    static func transcriptLines(_ transcript: String) -> [Line] {
        transcript.components(separatedBy: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("**["), let close = line.range(of: "] ["), let end = line.range(of: "]:**") else { return nil }
            let stamp = String(line[line.index(line.startIndex, offsetBy: 3)..<close.lowerBound])
            guard let seconds = MarkdownWriter.clockSeconds(stamp), close.upperBound <= end.lowerBound else { return nil }
            let speaker = String(line[close.upperBound..<end.lowerBound])
            let text = String(line[end.upperBound...]).trimmingCharacters(in: .whitespaces)
            return Line(time: seconds, speaker: speaker, text: text)
        }
    }
}

/// Wall time against the Mac's awake clock: their difference is the time spent asleep.
struct SleepAwareTimer {
    private let wallStart = Date()
    private let awakeStart = ProcessInfo.processInfo.systemUptime

    var elapsed: Double { Date().timeIntervalSince(wallStart) }
    /// systemUptime stops while the Mac sleeps.
    var awake: Double { ProcessInfo.processInfo.systemUptime - awakeStart }
    var slept: Double { max(0, elapsed - awake) }
}
