import Foundation

// MARK: - The .md file

enum MarkdownWriter {
    static func title(for date: Date, locale: Locale, strings: MinutesStrings) -> String {
        "# \(strings.title) - \(Formatting.titleDate(date, locale: locale))"
    }

    static func render(title: String, strings: MinutesStrings, minutes: Minutes?, failure: String?, transcript: String, warnings: [String], locale: Locale = Locale(identifier: "en_US"), duration: Double? = nil) -> String {
        var md = "\(title)\n\n"
        for warning in warnings {
            md += "> **\(strings.warning):** \(oneLine(warning))\n\n"
        }

        md += "## \(strings.summary)\n"
        if let minutes {
            md += "\(minutes.summary.trimmingCharacters(in: .whitespacesAndNewlines))\n\n"
        } else {
            let reason = failure.map { oneLine($0) } ?? "unknown reason"
            md += "_\(String(format: strings.failure, reason))_\n\n"
        }

        md += "## \(strings.topics)\n"
        if let minutes {
            let topics = minutes.topics.filter { !oneLine($0.text).isEmpty }
            md += topics.isEmpty
                ? "- \(strings.noTopics)\n\n"
                : topics.map { "- \(oneLine($0.text))\(timeTag($0.at, duration: duration))\n" }.joined() + "\n"
        } else {
            md += "- _\(strings.notGenerated)_\n\n"
        }

        // The agenda, only when one was given: what happened to each item.
        let agenda = (minutes?.agenda ?? []).filter { !oneLine($0.item).isEmpty }
        if !agenda.isEmpty {
            md += "## \(strings.agenda)\n"
            for item in agenda {
                var line = "- **\(agendaStatus(item.status, strings: strings)):** \(oneLine(item.item))"
                if !oneLine(item.note).isEmpty { line += " — \(oneLine(item.note))" }
                md += line + timeTag(item.at, duration: duration) + "\n"
            }
            md += "\n"
        }

        md += "## \(strings.decisions)\n"
        if let minutes {
            let decisions = minutes.decisions.filter { !oneLine($0.text).isEmpty }
            if decisions.isEmpty {
                md += "- \(strings.noDecisions)\n\n"
            } else {
                md += decisions.map { "- \(oneLine($0.text))\(timeTag($0.at, duration: duration))\n" }.joined() + "\n"
            }
        } else {
            md += "- _\(strings.notGenerated)_\n\n"
        }

        md += "## \(strings.nextSteps)\n"
        if let minutes {
            let items = minutes.actionItems.filter { !$0.description.trimmingCharacters(in: .whitespaces).isEmpty }
            if items.isEmpty {
                md += "- \(strings.noActionItems)\n\n"
            } else {
                for item in items {
                    let owner = oneLine(item.owner).isEmpty ? strings.toBeDefined : oneLine(item.owner)
                    var line = "- [ ] \(oneLine(item.description)) — **\(strings.owner):** \(owner)"
                    if let due = dueText(item.due, locale: locale) { line += " — **\(strings.due):** \(due)" }
                    md += line + timeTag(item.at, duration: duration) + "\n"
                }
                md += "\n"
            }
        } else {
            md += "- _\(strings.notGenerated)_\n\n"
        }

        md += "---\n\n## \(strings.transcript)\n"
        let body = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        md += body.isEmpty ? "_\(strings.emptyTranscript)_\n" : "\(body)\n"
        return md
    }

    /// " — [hh:mm:ss]" when the AI gave a valid moment inside the meeting, otherwise "".
    static func timeTag(_ at: String, duration: Double?) -> String {
        guard let seconds = clockSeconds(at) else { return "" }
        if let duration, duration > 0, Double(seconds) > duration + 5 { return "" }
        return " — [\(Formatting.clock(Double(seconds)))]"
    }

    /// Seconds in a "hh:mm:ss" (or "mm:ss") timestamp, or nil.
    static func clockSeconds(_ text: String) -> Int? {
        let parts = oneLine(text).trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ":").map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let numbers = parts.compactMap { $0 }
        if numbers.dropFirst().contains(where: { $0 > 59 }) { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    /// A yyyy-MM-dd deadline written the way the meeting language writes dates, or nil.
    static func dueText(_ due: String, locale: Locale) -> String? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: oneLine(due)) else { return nil }
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        guard (2000...2100).contains(year) else { return nil }
        let out = DateFormatter()
        out.locale = locale
        out.setLocalizedDateFormatFromTemplate("ddMMyyyy")
        return out.string(from: date)
    }

    static func agendaStatus(_ status: String, strings: MinutesStrings) -> String {
        let order = ["decided", "discussed", "postponed", "not_discussed"]
        let index = order.firstIndex(of: status) ?? 1
        return strings.agendaStatus.indices.contains(index) ? strings.agendaStatus[index] : status
    }

    /// The agenda items of a minutes file written before, to ask about them again.
    static func agendaItems(in text: String, strings: MinutesStrings) -> String? {
        guard let start = text.range(of: "## \(strings.agenda)\n") else { return nil }
        let rest = text[start.upperBound...]
        let section = rest.components(separatedBy: "\n## ").first ?? String(rest)
        let items = section.components(separatedBy: "\n").compactMap { raw -> String? in
            guard raw.hasPrefix("- ") else { return nil }
            var line = String(raw.dropFirst(2))
            if let colon = line.range(of: ":** ") { line = String(line[colon.upperBound...]) }
            return line.components(separatedBy: " — ").first.map { "- " + $0 }
        }
        return items.isEmpty ? nil : items.joined(separator: "\n")
    }

    /// The meeting date written in a minutes title ("3 de março de 2026 às 10:15"), or nil.
    static func meetingDate(fromTitle text: String, locale: Locale) -> Date? {
        let parser = DateFormatter()
        parser.locale = locale
        parser.dateStyle = .long
        parser.timeStyle = .short
        if let date = parser.date(from: text) { return date }
        parser.timeStyle = .none
        return parser.date(from: text)
    }

    /// What the AI needs to turn "until Friday" into a date: the weekday and the date itself.
    static func meetingContext(date: Date, duration: Double?) -> String {
        let english = Locale(identifier: "en_US_POSIX")
        let iso = DateFormatter(); iso.locale = english; iso.dateFormat = "yyyy-MM-dd"
        let weekday = DateFormatter(); weekday.locale = english; weekday.dateFormat = "EEEE"
        var text = "Meeting date: \(weekday.string(from: date)), \(iso.string(from: date)) (\(Formatting.titleDate(date, locale: Locale(identifier: "en_US"))))."
        if let duration, duration > 0 { text += " Approximate duration: \(Formatting.elapsed(duration))." }
        return text
    }

    /// Puts the names the AI worked out from the conversation in place of the speaker labels
    /// ("[Reunião]" or "[Pessoa 2]" becomes "[Ana]"). "[You]" stays, so your lines stand out.
    static func namingSpeakers(_ transcript: String, _ speakers: [Minutes.SpeakerName], strings: MinutesStrings) -> String {
        var text = transcript
        for speaker in speakers {
            let label = speaker.label.trimmingCharacters(in: CharacterSet(charactersIn: "[] ").union(.whitespacesAndNewlines))
            let name = oneLine(speaker.name)
            guard !label.isEmpty, !name.isEmpty, name != label, name.count <= 40,
                  !MeetingLanguage.youLabels.contains(label), !MeetingLanguage.youLabels.contains(name),
                  // "Ana e Bruno" or "Ana, Bruno" is a group, not a speaker.
                  name.range(of: #"[,/&]| e | and | y | et | und "#, options: .regularExpression) == nil
            else { continue }
            text = text.replacingOccurrences(of: "] [\(label)]:**", with: "] [\(name)]:**")
        }
        return text
    }

    private static func list(_ items: [String]?, empty: String, missing: Bool, strings: MinutesStrings) -> String {
        if missing { return "- _\(strings.notGenerated)_\n\n" }
        let clean = (items ?? []).map { oneLine($0) }.filter { !$0.isEmpty }
        if clean.isEmpty { return "- \(empty)\n\n" }
        return clean.map { "- \($0)\n" }.joined() + "\n"
    }

    private static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func uniqueURL(for date: Date) -> URL {
        let base = "\(Formatting.fileDate.string(from: date))_Meeting"
        var url = Paths.minutesFolder.appendingPathComponent("\(base).md")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = Paths.minutesFolder.appendingPathComponent("\(base)_\(counter).md")
            counter += 1
        }
        return url
    }
}

// MARK: - From audio to .md

struct ProcessOutcome {
    let fileURL: URL
    let minutesGenerated: Bool
    let failure: String?
    let warnings: [String]
}

enum MeetingProcessor {
    /// Transcribes both tracks, builds the transcript, writes the minutes and saves the .md.
    /// If transcription fails, the recording is kept so it can be processed again.
    static func process(sessionDirectory dir: URL, progress: @escaping @Sendable (String) -> Void) async throws -> ProcessOutcome {
        let meta = SessionMeta.load(from: dir) ?? SessionMeta(startDate: Date())
        let locale = meta.language.map { Locale(identifier: $0) } ?? MeetingLanguage.locale
        let strings = MeetingLanguage.strings(for: locale)
        // The Mac must not fall asleep before the minutes are written (closing the lid still sleeps).
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Writing meeting minutes")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let micURL = dir.appendingPathComponent(SessionMeta.micFile)
        let systemURL = dir.appendingPathComponent(SessionMeta.systemFile)
        let startedAt = Date()
        let timer = SleepAwareTimer()

        progress("Transcribing…")
        try await Transcription.ensureModel(locale: locale)
        async let micPhrases = Transcription.transcribe(fileURL: micURL, locale: locale)
        async let systemPhrases = Transcription.transcribe(fileURL: systemURL, locale: locale)
        let separate = Settings.shared.separateVoices
        async let meetingVoices = separate ? VoiceSeparation.voices(in: systemURL, track: "meeting") : nil
        async let microphoneVoices = separate ? VoiceSeparation.voices(in: micURL, track: "microphone") : nil
        let (mic, system) = try await (micPhrases, systemPhrases)
        let (meetingTrack, microphoneTrack) = await (meetingVoices, microphoneVoices)
        let voices = meetingTrack?.turns ?? []
        var room: RoomVoices?
        if let meetingTrack, let microphoneTrack {
            let matches = VoiceSeparation.alsoInMeeting(microphone: microphoneTrack, meeting: meetingTrack)
            room = RoomVoices(turns: microphoneTrack.turns, matches: matches)
            if !matches.isEmpty {
                Log.info("Voices: \(matches.count) of \(microphoneTrack.prints.count) in the microphone are also in the meeting track, so their repeated words are left out.")
            }
        }
        // The glossary's corrections fix names the recognizer consistently gets wrong.
        let glossary = Glossary.load().forMeetings()
        let lines = TranscriptBuilder.build(micPhrases: mic, systemPhrases: system, voices: voices, room: room).map { line -> TranscriptLine in
            var fixed = line
            fixed.text = glossary.apply(to: line.text)
            return fixed
        }
        let transcript = TranscriptBuilder.markdown(lines, strings: strings)
        Log.info("Transcript ready: \(lines.count) lines in \(Int(Date().timeIntervalSince(startedAt))) s (\(MeetingLanguage.displayName(locale))).")

        let duration: Double = {
            if let end = meta.endDate { return end.timeIntervalSince(meta.startDate) }
            return lines.last?.end ?? 0
        }()
        var context = MarkdownWriter.meetingContext(date: meta.startDate, duration: duration)
        // Voices remembered from earlier meetings, when the person turned the library on.
        let people = Set(voices.map(\.person)).count
        let personLabel: (Int) -> String = { people >= 2 ? String(format: strings.person, $0) : strings.meeting }
        var voiceNotes: [String] = []
        let pt = strings.you == "Você"
        if Settings.shared.voiceLibrary, let meetingTrack {
            let suggestions = VoiceLibrary.shared.suggestions(for: meetingTrack)
            if !suggestions.isEmpty {
                let list = suggestions.sorted { $0.key < $1.key }
                    .map { "\(personLabel($0.key)) → \($0.value.name) (\(String(format: "%.2f", $0.value.likeness)))" }.joined(separator: ", ")
                voiceNotes.append(pt
                    ? "Nomes sugeridos pela biblioteca de vozes: \(list). Confira se estão certos."
                    : "Names suggested by the voice library: \(list). Check they are right.")
            }
            if let note = VoiceLibrary.promptNote(suggestions, personLabel: personLabel) {
                context += "\n" + note
                Log.info("Voice library: \(suggestions.sorted { $0.key < $1.key }.map { "\(personLabel($0.key)) ≈ \($0.value.name) (\(String(format: "%.2f", $0.value.likeness)))" }.joined(separator: ", ")).")
            }
        }
        // The agenda pasted before (or during) this meeting, used once.
        let agenda = meta.agenda ?? Settings.shared.takePendingAgenda()

        var minutes: Minutes?
        var failure: String?
        let engine = MinutesGenerator.currentEngine()
        if lines.isEmpty {
            failure = "no speech was recognized in the recording"
        } else if case .none = engine {
            failure = MinutesError.noEngine.localizedDescription
        } else {
            progress("Writing minutes…")
            do {
                let generationStart = Date()
                minutes = try await MinutesGenerator.generate(transcript: transcript, context: context, locale: locale, engine: engine, glossary: glossary.terms, agenda: agenda)
                if Settings.shared.voiceLibrary, let meetingTrack, let speakers = minutes?.speakers {
                    let learned = VoiceLibrary.shared.learn(from: speakers, track: meetingTrack, personLabel: personLabel)
                    if !learned.isEmpty {
                        voiceNotes.append(pt
                            ? "Vozes guardadas nesta reunião: \(learned.joined(separator: ", ")). Se alguém não concordou, esqueça a voz no menu Voice Library."
                            : "Voices remembered in this meeting: \(learned.joined(separator: ", ")). If someone did not agree, forget their voice in the Voice Library menu.")
                    }
                }
                Log.info("Minutes written by \(engine.label) in \(Int(Date().timeIntervalSince(generationStart))) s.")
            } catch {
                failure = error.localizedDescription
                Log.error("Could not write the minutes: \(error.localizedDescription)")
            }
        }

        try Paths.ensure(Paths.minutesFolder)
        let fileURL = MarkdownWriter.uniqueURL(for: meta.startDate)
        var warnings = meta.warnings

        // Almost no speech for a long recording means something went wrong with the audio:
        // keep it (even with "Keep Meeting Audio" off) so the meeting is not lost.
        let wordCount = TranscriptBuilder.wordCount(lines)
        let lowSpeech = MeetingProcessor.looksBroken(wordCount: wordCount, duration: duration)
        var keepRecording = false
        if Settings.shared.keepAudio || lowSpeech {
            let base = fileURL.deletingPathExtension().lastPathComponent
            var kept: [String] = []
            do {
                try Paths.ensure(Paths.audioArchiveFolder)
                for (source, suffix) in [(micURL, "you"), (systemURL, "meeting")] where FileManager.default.fileExists(atPath: source.path) {
                    let name = "\(base)_\(suffix).m4a"
                    try AudioArchiver.archive(source, to: Paths.audioArchiveFolder.appendingPathComponent(name))
                    kept.append(name)
                }
            } catch {
                Log.error("Could not keep the audio: \(error.localizedDescription)")
                keepRecording = lowSpeech
            }
            if lowSpeech {
                let place = keepRecording
                    ? "The recording was kept: use “Process Pending Recordings” in the menu to try again."
                    : "The audio was kept in the Audio folder next to this file (\(kept.joined(separator: ", "))), so the meeting is not lost."
                warnings.append("Only \(wordCount) word(s) were recognized in \(Formatting.elapsed(duration)) of recording: something probably went wrong with the audio. \(place)")
                Log.error("Little speech recognized (\(wordCount) words in \(Formatting.elapsed(duration))); audio kept.")
            }
        }

        let named = MarkdownWriter.namingSpeakers(transcript, minutes?.speakers ?? [], strings: strings)
        if let speakers = minutes?.speakers, named != transcript {
            Log.info("Speakers named from the conversation: \(speakers.filter { !$0.name.isEmpty }.map { "\($0.label) → \($0.name)" }.joined(separator: ", ")).")
        }
        let alerts = MeetingAlerts.check(.init(
            transcript: named, minutes: minutes, strings: strings, micPeak: meta.micPeak, systemPeak: meta.systemPeak,
            sleptWhileProcessing: timer.slept, processingSeconds: timer.awake
        ))
        if timer.slept >= 60 {
            Log.info("The Mac slept \(Formatting.elapsed(timer.slept)) while processing; the work itself took \(Formatting.elapsed(timer.awake)).")
        }
        for alert in alerts { Log.info("Check: \(alert)") }
        warnings += alerts + voiceNotes
        let markdown = MarkdownWriter.render(
            title: MarkdownWriter.title(for: meta.startDate, locale: locale, strings: strings),
            strings: strings,
            minutes: minutes,
            failure: failure,
            transcript: named,
            warnings: warnings,
            locale: locale,
            duration: duration
        )
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        Log.info("Minutes saved to \(fileURL.path).")

        if !keepRecording {
            try? FileManager.default.removeItem(at: dir)
        }
        AudioRetention.apply()

        return ProcessOutcome(fileURL: fileURL, minutesGenerated: minutes != nil, failure: failure, warnings: warnings)
    }

    /// True when a recording of at least 2 minutes produced fewer than 5 words per minute.
    /// A real conversation gives well over 50; this only happens when the audio was broken.
    static func looksBroken(wordCount: Int, duration: Double) -> Bool {
        duration >= 120 && Double(wordCount) < duration / 60 * 5
    }

    /// Reads an existing .md, sends its transcript to the AI again and rewrites the minutes part.
    static func regenerateMinutes(in fileURL: URL) async throws -> MinutesEngine {
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Writing meeting minutes")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        guard let detected = MeetingLanguage.detect(in: text) else {
            throw MinutesError.invalidResponse("the file has no “Full Transcript” section")
        }
        let strings = detected.strings
        let glossary = Glossary.load().forMeetings()
        let transcript = glossary.apply(to: String(text[detected.heading.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
        guard !transcript.isEmpty, transcript != "_\(strings.emptyTranscript)_" else {
            throw MinutesError.invalidResponse("the transcript in this file is empty")
        }
        let title = text.components(separatedBy: "\n").first(where: { $0.hasPrefix("# ") })
            ?? "# \(strings.title) - \(fileURL.deletingPathExtension().lastPathComponent)"
        let dateText = title.replacingOccurrences(of: "# \(strings.title) - ", with: "")
        let engine = MinutesGenerator.currentEngine()
        if case .none = engine { throw MinutesError.noEngine }
        let duration = MeetingAlerts.transcriptLines(transcript).last.map { Double($0.time) }
        let context = MarkdownWriter.meetingDate(fromTitle: dateText, locale: detected.locale)
            .map { MarkdownWriter.meetingContext(date: $0, duration: duration) } ?? "Meeting date: \(dateText)."
        let minutes = try await MinutesGenerator.generate(
            transcript: transcript, context: context, locale: detected.locale, engine: engine, glossary: glossary.terms,
            agenda: MarkdownWriter.agendaItems(in: text, strings: strings)
        )
        let named = MarkdownWriter.namingSpeakers(transcript, minutes.speakers, strings: strings)
        // Earlier warnings about the recording stay; the checks are made again.
        let kept = text.components(separatedBy: "\n").filter { $0.hasPrefix("> **\(strings.warning):** ") }
            .map { String($0.dropFirst("> **\(strings.warning):** ".count)) }
            .filter { !MeetingAlerts.isCheck($0) }
        let alerts = MeetingAlerts.check(.init(
            transcript: named, minutes: minutes, strings: strings, micPeak: nil, systemPeak: nil,
            sleptWhileProcessing: 0, processingSeconds: 0
        ))
        let markdown = MarkdownWriter.render(
            title: title, strings: strings, minutes: minutes, failure: nil, transcript: named,
            warnings: kept + alerts, locale: detected.locale, duration: duration
        )
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        return engine
    }
}
