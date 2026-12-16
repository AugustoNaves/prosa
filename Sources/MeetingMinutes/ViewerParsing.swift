import Foundation

// Reading the minutes files for the viewer. Foundation only (no AppKit, no app settings), so it can
// be checked on its own against real files.

// MARK: - Times

/// A transcript time ("00:12:34") as seconds from the start of the recording, and back.
enum MinutesTime {
    static func seconds(_ stamp: String) -> Int? {
        let parts = stamp.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0
        for part in parts {
            guard let value = part, value >= 0 else { return nil }
            total = total * 60 + value
        }
        return total
    }

    static func stamp(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// "[00:12:34]" (or "[12:34]") at the very end of a line, with the dash before it.
    private static let trailing = try? NSRegularExpression(
        pattern: #"\s*(?:[—–-]\s*)?\[(\d{1,2}:\d{2}(?::\d{2})?)\]\s*\.?\s*$"#
    )

    /// Splits a trailing "— [00:12:34]" off a line: the text without it, and the time (hh:mm:ss).
    static func splitTrailing(_ text: String) -> (text: String, time: String?) {
        let range = NSRange(text.startIndex..., in: text)
        guard let regex = trailing, let match = regex.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text), let found = Range(match.range(at: 1), in: text),
              let value = seconds(String(text[found]))
        else { return (text, nil) }
        let rest = String(text[..<whole.lowerBound]).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return (text, nil) }
        return (rest, stamp(value))
    }
}

// MARK: - Words in several languages

/// Lower case, no accents: how headings, labels and searches are compared.
func viewerFold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
}

/// The fixed words the app writes, in every language it writes minutes in (folded).
enum MinutesVocabulary {
    static let summary = ["resumo executivo", "executive summary", "resumen ejecutivo", "resume", "zusammenfassung", "sintesi"]
    static let topics = ["principais topicos discutidos", "key topics discussed", "principales temas tratados",
                         "principaux sujets abordes", "wichtigste themen", "principali argomenti discussi"]
    static let agenda = ["pauta", "agenda", "orden del dia", "ordre du jour", "tagesordnung", "ordine del giorno"]
    static let decisions = ["decisoes tomadas", "decisions made", "decisiones tomadas", "decisions prises",
                            "getroffene entscheidungen", "decisioni prese"]
    static let tasks = ["proximos passos / tarefas", "next steps / action items", "proximos pasos / tareas",
                        "prochaines etapes / actions", "nachste schritte / aufgaben", "prossimi passi / attivita"]
    static let transcript = ["transcricao completa", "full transcript", "transcripcion completa",
                             "transcription complete", "vollstandiges transkript", "trascrizione completa"]

    static let owner = ["responsavel", "owner", "responsable", "verantwortlich", "responsabile", "assignee"]
    static let due = ["prazo", "due", "due date", "deadline", "plazo", "fecha limite", "echeance", "frist", "fallig", "scadenza"]

    static let decided = ["decidido", "decided", "decide", "entschieden", "deciso"]
    static let discussed = ["discutido", "discussed", "discute", "besprochen", "discusso"]
    static let postponed = ["adiado", "postponed", "aplazado", "pospuesto", "reporte", "vertagt", "rinviato"]
    static let notDiscussed = ["nao discutido", "not discussed", "no discutido", "non discute", "nicht besprochen", "non discusso"]

    static let toBeDefined = Set<String>(["a definir", "tbd", "por definir", "a definire", "offen", "da definire", "sem dono", "sem responsavel", "unassigned", "none", "-"])
    static let personPrefixes = ["pessoa ", "person ", "persona ", "personne "]

    /// Lines the app writes when a section is empty or was not generated.
    static let placeholders = Set<String>([
        "nenhum topico identificado.", "nenhuma decisao registrada.", "nenhuma tarefa combinada.",
        "no topics identified.", "no decisions recorded.", "no action items agreed.",
        "no se identificaron temas.", "no se registraron decisiones.", "no se acordaron tareas.",
        "aucun sujet identifie.", "aucune decision enregistree.", "aucune action convenue.",
        "keine themen erkannt.", "keine entscheidungen festgehalten.", "keine aufgaben vereinbart.",
        "nessun argomento individuato.", "nessuna decisione registrata.", "nessuna attivita concordata.",
    ])

    static func isPlaceholder(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("_"), t.hasSuffix("_") { return true }
        return placeholders.contains(viewerFold(t))
    }

    static func section(forHeading heading: String) -> MinutesSection {
        let h = viewerFold(heading).trimmingCharacters(in: .whitespaces)
        func any(_ names: [String]) -> Bool { names.contains { h == $0 || h.hasPrefix($0 + " ") || h.hasPrefix($0 + ":") || h.hasPrefix($0 + " (") } }
        if any(transcript) { return .transcript }
        if any(decisions) { return .decisions }
        if any(tasks) { return .tasks }
        if any(agenda) { return .agenda }
        if any(topics) { return .topics }
        if any(summary) { return .summary }
        return .other
    }
}

// MARK: - Structured lines

/// Which part of the minutes a line is in.
enum MinutesSection: String, Hashable, Sendable {
    case header, summary, topics, agenda, decisions, tasks, transcript, other
}

/// "- [ ] text — **Responsável:** Name — **Prazo:** 18/12/2026 — [00:12:34]"
struct MinutesTask: Hashable, Sendable {
    var text: String
    var owner: String?
    var due: String?
    var time: String?
    var done: Bool

    static func parse(_ body: String, done: Bool) -> MinutesTask {
        let (rest, time) = MinutesTime.splitTrailing(body)
        var textParts: [String] = []
        var owner: String?, due: String?
        var unknown: [String] = []
        var seenLabel = false
        // The text may itself contain " — ": only "**Label:** value" parts (and a bare date after them) are fields.
        for segment in rest.components(separatedBy: " — ") {
            if let (label, value) = MinutesTask.labeled(segment) {
                seenLabel = true
                let l = viewerFold(label)
                if MinutesVocabulary.due.contains(l) { due = value }
                else if MinutesVocabulary.owner.contains(l) { owner = value }
                else { unknown.append(value) }
            } else if seenLabel, due == nil, MinutesTask.looksLikeDate(segment) {
                due = segment.trimmingCharacters(in: .whitespaces)
            } else {
                textParts.append(segment)
            }
        }
        // A label the viewer does not know (a language added later): first is the owner, a date is the due date.
        for value in unknown {
            if due == nil, looksLikeDate(value) { due = value } else if owner == nil { owner = value }
        }
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return t
        }
        let text = textParts.joined(separator: " — ").trimmingCharacters(in: .whitespaces)
        return MinutesTask(text: text.isEmpty ? rest : text, owner: clean(owner), due: clean(due), time: time, done: done)
    }

    private static let labelPattern = try? NSRegularExpression(pattern: #"^\s*\*\*([^*]{1,40}?):\*\*\s*(.*)$"#)

    /// "**Label:** value" → (Label, value).
    static func labeled(_ segment: String) -> (String, String)? {
        let range = NSRange(segment.startIndex..., in: segment)
        guard let regex = labelPattern, let match = regex.firstMatch(in: segment, range: range),
              let label = Range(match.range(at: 1), in: segment), let value = Range(match.range(at: 2), in: segment)
        else { return nil }
        return (String(segment[label]).trimmingCharacters(in: .whitespaces), String(segment[value]).trimmingCharacters(in: .whitespaces))
    }

    static func looksLikeDate(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.count <= 12 && t.range(of: #"^\d{1,4}[/.-]\d{1,2}([/.-]\d{1,4})?$"#, options: .regularExpression) != nil
    }
}

/// "- **Decidido:** item — short note — [00:10:00]"
struct MinutesAgendaItem: Hashable, Sendable {
    enum Status: Hashable, Sendable { case decided, discussed, postponed, notDiscussed, other }
    var status: Status
    var label: String
    var text: String
    var note: String?
    var time: String?

    static func status(for label: String) -> Status? {
        let l = viewerFold(label).trimmingCharacters(in: .whitespaces)
        if MinutesVocabulary.notDiscussed.contains(l) { return .notDiscussed }
        if MinutesVocabulary.decided.contains(l) { return .decided }
        if MinutesVocabulary.discussed.contains(l) { return .discussed }
        if MinutesVocabulary.postponed.contains(l) { return .postponed }
        return nil
    }

    /// The agenda item in a bullet's body, if it is one (any "**Label:**" inside the agenda section,
    /// only the known statuses elsewhere).
    static func parse(_ body: String, inAgenda: Bool) -> MinutesAgendaItem? {
        guard let (label, value) = MinutesTask.labeled(body) else { return nil }
        let status = status(for: label)
        guard status != nil || inAgenda else { return nil }
        let (rest, time) = MinutesTime.splitTrailing(value)
        var text = rest, note: String?
        if let dash = rest.range(of: " — ") {
            text = String(rest[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
            let n = String(rest[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
            note = n.isEmpty ? nil : n
        }
        return MinutesAgendaItem(status: status ?? .other, label: label, text: text, note: note, time: time)
    }
}

/// One line of a minutes file, in the shapes the app writes (it is not a general Markdown reader).
enum MinutesLine: Hashable, Sendable {
    case title(String)
    case warning(String)
    case heading(String)
    case task(MinutesTask)
    case agenda(MinutesAgendaItem)
    case bullet(String, time: String?)
    case transcript(time: String, speaker: String, text: String)
    case note(String)
    case paragraph(String)
    case divider

    private static let transcriptPattern = try? NSRegularExpression(pattern: #"^\*\*\[(\d{2}:\d{2}:\d{2})\] \[([^\]]+)\]:\*\* ?(.*)$"#)

    static func timestamp(in line: String) -> String? {
        guard line.hasPrefix("**["), line.count > 12 else { return nil }
        let start = line.index(line.startIndex, offsetBy: 3)
        let end = line.index(start, offsetBy: 8)
        let stamp = String(line[start..<end])
        return stamp.allSatisfy { $0.isNumber || $0 == ":" } ? stamp : nil
    }

    static func parse(_ text: String) -> [MinutesLine] { parseEntries(text).map(\.line) }

    /// Every line with the section it is in.
    static func parseEntries(_ text: String) -> [MinutesEntry] {
        var entries: [MinutesEntry] = []
        var section: MinutesSection = .header
        var pastDivider = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let parsed: MinutesLine
            if line == "---" {
                pastDivider = true
                parsed = .divider
            } else if line.hasPrefix("# ") {
                parsed = .title(String(line.dropFirst(2)))
            } else if line.hasPrefix("## ") {
                let heading = String(line.dropFirst(3))
                section = MinutesVocabulary.section(forHeading: heading)
                if section == .other, pastDivider { section = .transcript }
                parsed = .heading(heading)
            } else if line.hasPrefix("> ") {
                parsed = .warning(String(line.dropFirst(2)))
            } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                parsed = .task(MinutesTask.parse(String(line.dropFirst(6)), done: !line.hasPrefix("- [ ] ")))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let body = String(line.dropFirst(2))
                // Topics may start with "**Subject:**": never agenda items there. Every bullet that is not
                // an agenda item (topics, decisions…) keeps its trailing "— [hh:mm:ss]" as a clickable time.
                if section != .transcript, section != .summary, section != .topics,
                   let item = MinutesAgendaItem.parse(body, inAgenda: section == .agenda) {
                    parsed = .agenda(item)
                } else {
                    let (rest, time) = MinutesTime.splitTrailing(body)
                    parsed = .bullet(rest, time: time)
                }
            } else if let match = transcriptPattern?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let time = Range(match.range(at: 1), in: line), let speaker = Range(match.range(at: 2), in: line),
                      let body = Range(match.range(at: 3), in: line) {
                parsed = .transcript(time: String(line[time]), speaker: String(line[speaker]), text: String(line[body]))
            } else if line.hasPrefix("_"), line.hasSuffix("_"), line.count > 1 {
                parsed = .note(String(line.dropFirst().dropLast()))
            } else {
                parsed = .paragraph(line)
            }
            entries.append(MinutesEntry(line: parsed, section: section))
        }
        return assignUnknownSections(entries)
    }

    /// Headings the viewer does not know (a language added later): the order the app writes them in
    /// tells what they are — first the summary, the one with "- [ ]" is the tasks, the one before it the decisions.
    private static func assignUnknownSections(_ entries: [MinutesEntry]) -> [MinutesEntry] {
        var headingIndices: [Int] = []
        for (i, e) in entries.enumerated() { if case .heading = e.line { headingIndices.append(i) } }
        guard headingIndices.contains(where: { entries[$0].section == .other }) else { return entries }
        var result = entries
        func range(ofHeading h: Int) -> Range<Int> {
            let start = headingIndices[h]
            let end = h + 1 < headingIndices.count ? headingIndices[h + 1] : entries.count
            return start..<end
        }
        func setSection(_ h: Int, _ s: MinutesSection) {
            for i in range(ofHeading: h) { result[i] = MinutesEntry(line: result[i].line, section: s) }
        }
        for h in headingIndices.indices where result[headingIndices[h]].section == .other {
            let r = range(ofHeading: h)
            let hasTasks = r.contains { if case .task = entries[$0].line { return true } else { return false } }
            if hasTasks { setSection(h, .tasks) } else if h == 0 { setSection(h, .summary) }
        }
        for h in headingIndices.indices.dropLast() where result[headingIndices[h]].section == .other
            && result[headingIndices[h + 1]].section == .tasks {
            setSection(h, .decisions)
        }
        return result
    }
}

struct MinutesEntry: Hashable, Sendable {
    let line: MinutesLine
    let section: MinutesSection

    /// The time at the end of a decision, task or agenda item.
    var itemTime: String? {
        switch line {
        case let .task(task): return task.time
        case let .agenda(item): return item.time
        case let .bullet(_, time): return time
        default: return nil
        }
    }
}

// MARK: - One minutes file

/// A minutes file in the minutes folder, read for the viewer.
struct MinutesDocument: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let title: String
    let excerpt: String
    let duration: String?
    let text: String
    let entries: [MinutesEntry]
    /// File modification date when it was read (to reuse it while the file does not change).
    let modified: Date?

    var id: URL { url }

    static func == (a: MinutesDocument, b: MinutesDocument) -> Bool {
        a.url == b.url && a.modified == b.modified && a.text.utf8.count == b.text.utf8.count
    }

    func hash(into hasher: inout Hasher) { hasher.combine(url) }

    private static let fileDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm"
        return f
    }()

    static func load(_ url: URL) -> MinutesDocument? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let lines = text.components(separatedBy: .newlines)
        let name = url.deletingPathExtension().lastPathComponent
        let date = fileDate.date(from: String(name.prefix(16))) ?? modified ?? Date()
        let title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? name

        // The first paragraph under the first section (the summary).
        var excerpt = ""
        if let start = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
            excerpt = lines[(start + 1)...].first { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix(">") && !t.hasPrefix("-")
            } ?? ""
        }
        excerpt = excerpt.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "**", with: "")

        // Duration: the last timestamp of the transcript.
        let lastStamp = lines.reversed().lazy.compactMap { MinutesLine.timestamp(in: $0) }.first
        return MinutesDocument(url: url, date: date, title: title, excerpt: excerpt,
                               duration: lastStamp.flatMap(readableDuration), text: text,
                               entries: MinutesLine.parseEntries(text), modified: modified)
    }

    /// "00:12:30" → "12 min", "01:05:06" → "1h05"; nil under a minute.
    static func readableDuration(_ stamp: String) -> String? {
        let parts = stamp.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let minutes = parts[0] * 60 + parts[1]
        guard minutes >= 1 else { return nil }
        return minutes < 60 ? "\(minutes) min" : String(format: "%dh%02d", minutes / 60, minutes % 60)
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Everything above the transcript (the minutes themselves), for copying.
    var minutesPart: String {
        guard let divider = text.range(of: "\n---\n") else { return text }
        return String(text[..<divider.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The transcript line at the given time or just before it (the first line when the time is earlier).
    func transcriptEntry(atOrBefore seconds: Int) -> Int? {
        var best: Int?
        var first: Int?
        for (index, entry) in entries.enumerated() {
            guard case let .transcript(time, _, _) = entry.line, let s = MinutesTime.seconds(time) else { continue }
            if first == nil { first = index }
            if s <= seconds { best = index } else { break }
        }
        return best ?? first
    }

    /// Decisions (not placeholders) and tasks, in file order, with their entry index.
    var decisions: [(index: Int, text: String, time: String?)] {
        entries.enumerated().compactMap { index, entry in
            guard entry.section == .decisions, case let .bullet(text, time) = entry.line,
                  !MinutesVocabulary.isPlaceholder(text) else { return nil }
            return (index, text, time)
        }
    }

    var tasks: [(index: Int, task: MinutesTask)] {
        entries.enumerated().compactMap { index, entry in
            guard case let .task(task) = entry.line, !MinutesVocabulary.isPlaceholder(task.text) else { return nil }
            return (index, task)
        }
    }
}
