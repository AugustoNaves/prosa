import Foundation

// MARK: - The .md file

enum MarkdownWriter {
    static func title(for date: Date, locale: Locale, strings: MinutesStrings) -> String {
        "# \(strings.title) - \(Formatting.titleDate(date, locale: locale))"
    }

    static func render(title: String, strings: MinutesStrings, minutes: Minutes?, failure: String?, transcript: String, warnings: [String]) -> String {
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
        md += list(minutes?.topics, empty: strings.noTopics, missing: minutes == nil, strings: strings)

        md += "## \(strings.decisions)\n"
        md += list(minutes?.decisions, empty: strings.noDecisions, missing: minutes == nil, strings: strings)

        md += "## \(strings.nextSteps)\n"
        if let minutes {
            let items = minutes.actionItems.filter { !$0.description.trimmingCharacters(in: .whitespaces).isEmpty }
            if items.isEmpty {
                md += "- \(strings.noActionItems)\n\n"
            } else {
                for item in items {
                    let owner = oneLine(item.owner).isEmpty ? strings.toBeDefined : oneLine(item.owner)
                    md += "- [ ] \(oneLine(item.description)) — **\(strings.owner):** \(owner)\n"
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
        let glossary = Glossary.load()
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
        let context = "Meeting date: \(Formatting.titleDate(meta.startDate, locale: Locale(identifier: "en_US"))). Approximate duration: \(Formatting.elapsed(duration))."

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
                minutes = try await MinutesGenerator.generate(transcript: transcript, context: context, locale: locale, engine: engine, glossary: glossary.terms)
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
        let markdown = MarkdownWriter.render(
            title: MarkdownWriter.title(for: meta.startDate, locale: locale, strings: strings),
            strings: strings,
            minutes: minutes,
            failure: failure,
            transcript: named,
            warnings: warnings
        )
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        Log.info("Minutes saved to \(fileURL.path).")

        if !keepRecording {
            try? FileManager.default.removeItem(at: dir)
        }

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
        let glossary = Glossary.load()
        let transcript = glossary.apply(to: String(text[detected.heading.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
        guard !transcript.isEmpty, transcript != "_\(strings.emptyTranscript)_" else {
            throw MinutesError.invalidResponse("the transcript in this file is empty")
        }
        let title = text.components(separatedBy: "\n").first(where: { $0.hasPrefix("# ") })
            ?? "# \(strings.title) - \(fileURL.deletingPathExtension().lastPathComponent)"
        let dateText = title.replacingOccurrences(of: "# \(strings.title) - ", with: "")
        let engine = MinutesGenerator.currentEngine()
        if case .none = engine { throw MinutesError.noEngine }
        let minutes = try await MinutesGenerator.generate(
            transcript: transcript, context: "Meeting date: \(dateText).", locale: detected.locale, engine: engine, glossary: glossary.terms
        )
        let named = MarkdownWriter.namingSpeakers(transcript, minutes.speakers, strings: strings)
        let markdown = MarkdownWriter.render(title: title, strings: strings, minutes: minutes, failure: nil, transcript: named, warnings: [])
        try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
        return engine
    }
}
