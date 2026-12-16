import AppKit
import Foundation

// Viewer-only state saved next to the minutes (.prosa-viewer.json inside the minutes folder),
// so the Markdown files stay plain and untouched. Foundation only, so it can be tested on its own.

struct ViewerTaskEdit: Codable, Hashable, Sendable {
    var done: Bool?
    var text: String?
    var owner: String?
    var due: String?

    var isEmpty: Bool {
        done == nil && text == nil && owner == nil && due == nil
    }
}

struct ViewerMeetingNotes: Codable, Hashable, Sendable {
    var reviewed: Bool = false
    /// Keyed by 0-based task ordinal in the meeting ("0", "1", ...).
    var taskEdits: [String: ViewerTaskEdit] = [:]
    /// Meeting-wide speaker renames: original label → new name.
    var speakerRenames: [String: String] = [:]
    /// Single-line speaker overrides, keyed by 0-based transcript line ordinal ("0", "1", ...).
    var lineSpeakerRenames: [String: String] = [:]

    var isEmpty: Bool {
        !reviewed && taskEdits.isEmpty && speakerRenames.isEmpty && lineSpeakerRenames.isEmpty
    }
}

struct ViewerStoreFile: Codable, Equatable, Sendable {
    var version: Int = 1
    /// Keyed by the minutes filename (e.g. "2026-12-16_09-30_Meeting.md"), so moving the folder keeps edits.
    var meetings: [String: ViewerMeetingNotes] = [:]
}

/// Actionable alerts computed for one meeting (after applying local edits).
struct MeetingAttention: Hashable, Sendable {
    let unreviewed: Bool
    /// Unnamed voices still present (e.g. "Pessoa 2"), sorted.
    let unnamedVoices: [String]
    /// 0-based task ordinals of pending tasks without a real owner.
    let ownerlessTaskOrdinals: [Int]

    var hasAttention: Bool {
        unreviewed || !unnamedVoices.isEmpty || !ownerlessTaskOrdinals.isEmpty
    }

    var badgeCount: Int {
        unnamedVoices.count + ownerlessTaskOrdinals.count
    }

    var totalCount: Int {
        (unreviewed ? 1 : 0) + badgeCount
    }
}

/// Due-date parsing and grouping for the Tasks view.
enum MinutesDueDate {
    enum Bucket: Int, CaseIterable, Hashable {
        case overdue = 0
        case thisWeek = 1
        case upcoming = 2
        case noDue = 3
    }

    private static let parsers: [DateFormatter] = {
        let formats = ["dd/MM/yyyy", "MM/dd/yyyy", "yyyy-MM-dd", "dd.MM.yyyy", "dd-MM-yyyy", "dd/MM/yy", "MM/dd/yy"]
        return formats.map { fmt in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = fmt
            f.isLenient = false
            return f
        }
    }()

    /// Parses a human due string ("18/12/2026", "2026-12-18", "18/12") into a local calendar day.
    static func parse(_ raw: String?, referenceDate: Date = Date()) -> Date? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let cal = Calendar.current
        for parser in parsers {
            if let date = parser.date(from: s) {
                return cal.startOfDay(for: date)
            }
        }
        // Short form without year: dd/MM or dd-MM (interpreted with the meeting's year).
        let parts = s.split { $0 == "/" || $0 == "-" || $0 == "." }.compactMap { Int($0) }
        if parts.count == 2 {
            let year = cal.component(.year, from: referenceDate)
            var comps = DateComponents()
            comps.year = year
            if parts[0] <= 31 && parts[1] <= 12 {
                comps.day = parts[0]
                comps.month = parts[1]
            } else if parts[0] <= 12 && parts[1] <= 31 {
                comps.month = parts[0]
                comps.day = parts[1]
            }
            if let date = cal.date(from: comps) {
                return cal.startOfDay(for: date)
            }
        }
        return nil
    }

    static func bucket(for due: String?, referenceDate: Date, now: Date = Date()) -> Bucket {
        guard let date = parse(due, referenceDate: referenceDate) else { return .noDue }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        if date < today { return .overdue }
        let nextWeek = cal.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 86_400)
        if date <= nextWeek { return .thisWeek }
        return .upcoming
    }

    static func isOverdue(_ due: String?, done: Bool, referenceDate: Date, now: Date = Date()) -> Bool {
        !done && bucket(for: due, referenceDate: referenceDate, now: now) == .overdue
    }
}

/// Helpers to check whether a speaker or owner counts as missing/unnamed.
enum ViewerChecks {
    static func isUnnamedVoice(_ speaker: String) -> Bool {
        let folded = viewerFold(speaker).trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in MinutesVocabulary.personPrefixes where folded.hasPrefix(prefix) {
            let rest = folded.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty && rest.allSatisfy(\.isNumber) { return true }
        }
        return false
    }

    static func isOwnerless(_ owner: String?) -> Bool {
        guard let owner else { return true }
        let folded = viewerFold(owner).trimmingCharacters(in: .whitespacesAndNewlines)
        return folded.isEmpty || MinutesVocabulary.toBeDefined.contains(folded)
    }
}

/// Holds and persists all viewer-side edits in `.prosa-viewer.json` inside the minutes folder.
@MainActor
final class ViewerStore: ObservableObject {
    nonisolated static let fileName = ".prosa-viewer.json"
    static let shared = ViewerStore()

    @Published private(set) var state: ViewerStoreFile = ViewerStoreFile()
    private let fileURLProvider: () -> URL

    init(fileURLProvider: @escaping () -> URL = { Paths.minutesFolder.appendingPathComponent(ViewerStore.fileName) }) {
        self.fileURLProvider = fileURLProvider
        load()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ViewerStore.shared.flush() }
        }
    }

    var fileURL: URL { fileURLProvider() }

    func load() {
        // An edit still waiting to be written must not be replaced by the older file.
        flush()
        let url = fileURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ViewerStoreFile.self, from: data)
        else { return }
        if decoded != state { state = decoded }
    }

    /// Edits are written a moment later, off the main thread, so clicking through tasks stays smooth
    /// (several quick edits become one write).
    private var pendingSave: DispatchWorkItem?
    private static let writer = DispatchQueue(label: "prosa.viewer.store", qos: .utility)

    private func save() {
        pendingSave?.cancel()
        let url = fileURL
        let snapshot = state
        let work = DispatchWorkItem {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(snapshot).write(to: url, options: .atomic)
            } catch {
                Log.error("Could not save viewer state: \(error.localizedDescription)")
            }
        }
        pendingSave = work
        Self.writer.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Writes any edit still waiting (when the window closes or the app quits).
    func flush() {
        guard let work = pendingSave else { return }
        pendingSave = nil
        work.cancel()
        let url = fileURL
        let snapshot = state
        Self.writer.sync {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? encoder.encode(snapshot).write(to: url, options: .atomic)
        }
    }

    // MARK: - Per-meeting results, computed once

    typealias ResolvedTask = (ordinal: Int, entryIndex: Int, original: MinutesTask, task: MinutesTask)

    /// What the window shows for a meeting (alerts, tasks, names) used to be recomputed on every
    /// redraw by walking the whole transcript. It is now kept until the file or its edits change.
    private struct Derived {
        let modified: Date?
        let entryCount: Int
        let notes: ViewerMeetingNotes
        var tasks: [ResolvedTask]?
        var attention: MeetingAttention?
        var suggestions: [String]?
    }

    private var derived: [URL: Derived] = [:]

    private func cached<T>(_ doc: MinutesDocument, _ path: WritableKeyPath<Derived, T?>, _ compute: () -> T) -> T {
        let notes = notes(for: doc)
        var entry = derived[doc.url]
        if entry == nil || entry!.modified != doc.modified || entry!.entryCount != doc.entries.count || entry!.notes != notes {
            entry = Derived(modified: doc.modified, entryCount: doc.entries.count, notes: notes)
        }
        if let value = entry![keyPath: path] {
            derived[doc.url] = entry
            return value
        }
        let value = compute()
        entry![keyPath: path] = value
        derived[doc.url] = entry
        return value
    }

    private func key(for doc: MinutesDocument) -> String { doc.url.lastPathComponent }

    func notes(for doc: MinutesDocument) -> ViewerMeetingNotes {
        state.meetings[key(for: doc)] ?? ViewerMeetingNotes()
    }

    private func mutate(doc: MinutesDocument, _ update: (inout ViewerMeetingNotes) -> Void) {
        let k = key(for: doc)
        var notes = state.meetings[k] ?? ViewerMeetingNotes()
        update(&notes)
        if notes.isEmpty {
            state.meetings.removeValue(forKey: k)
        } else {
            state.meetings[k] = notes
        }
        save()
    }

    // MARK: - Reviewed

    func isReviewed(_ doc: MinutesDocument) -> Bool {
        notes(for: doc).reviewed
    }

    func setReviewed(_ reviewed: Bool, for doc: MinutesDocument) {
        mutate(doc: doc) { $0.reviewed = reviewed }
    }

    func toggleReviewed(for doc: MinutesDocument) {
        setReviewed(!isReviewed(doc), for: doc)
    }

    // MARK: - Tasks

    /// Returns the task with local edits applied.
    func resolvedTask(ordinal: Int, original: MinutesTask, in doc: MinutesDocument) -> MinutesTask {
        guard let edit = notes(for: doc).taskEdits[String(ordinal)] else { return original }
        var result = original
        if let done = edit.done { result.done = done }
        if let text = edit.text { result.text = text }
        if let owner = edit.owner { result.owner = owner.isEmpty ? nil : owner }
        if let due = edit.due { result.due = due.isEmpty ? nil : due }
        return result
    }

    func hasTaskEdit(ordinal: Int, in doc: MinutesDocument) -> Bool {
        guard let edit = notes(for: doc).taskEdits[String(ordinal)] else { return false }
        return edit.text != nil || edit.owner != nil || edit.due != nil
    }

    func toggleTaskDone(ordinal: Int, original: MinutesTask, in doc: MinutesDocument) {
        let current = resolvedTask(ordinal: ordinal, original: original, in: doc).done
        let next = !current
        mutate(doc: doc) { notes in
            var edit = notes.taskEdits[String(ordinal)] ?? ViewerTaskEdit()
            edit.done = (next == original.done) ? nil : next
            if edit.isEmpty { notes.taskEdits.removeValue(forKey: String(ordinal)) }
            else { notes.taskEdits[String(ordinal)] = edit }
        }
    }

    func updateTask(ordinal: Int, original: MinutesTask, text: String, owner: String, due: String, in doc: MinutesDocument) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOwner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDue = due.trimmingCharacters(in: .whitespacesAndNewlines)
        mutate(doc: doc) { notes in
            var edit = notes.taskEdits[String(ordinal)] ?? ViewerTaskEdit()
            edit.text = (cleanText.isEmpty || cleanText == original.text) ? nil : cleanText
            edit.owner = (cleanOwner == (original.owner ?? "")) ? nil : cleanOwner
            edit.due = (cleanDue == (original.due ?? "")) ? nil : cleanDue
            if edit.isEmpty { notes.taskEdits.removeValue(forKey: String(ordinal)) }
            else { notes.taskEdits[String(ordinal)] = edit }
        }
    }

    func resetTask(ordinal: Int, in doc: MinutesDocument) {
        mutate(doc: doc) { notes in
            guard var edit = notes.taskEdits[String(ordinal)] else { return }
            edit.text = nil
            edit.owner = nil
            edit.due = nil
            if edit.isEmpty { notes.taskEdits.removeValue(forKey: String(ordinal)) }
            else { notes.taskEdits[String(ordinal)] = edit }
        }
    }

    // MARK: - Speakers

    func resolvedSpeaker(transcriptOrdinal: Int, original: String, in doc: MinutesDocument) -> String {
        let n = notes(for: doc)
        if let single = n.lineSpeakerRenames[String(transcriptOrdinal)], !single.isEmpty {
            return single
        }
        if let all = n.speakerRenames[original], !all.isEmpty {
            return all
        }
        return original
    }

    func hasSpeakerOverride(transcriptOrdinal: Int, original: String, in doc: MinutesDocument) -> Bool {
        let n = notes(for: doc)
        return n.lineSpeakerRenames[String(transcriptOrdinal)] != nil || n.speakerRenames[original] != nil
    }

    func renameSpeaker(original: String, to newName: String, transcriptOrdinal: Int, allInMeeting: Bool, in doc: MinutesDocument) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        mutate(doc: doc) { notes in
            if allInMeeting {
                if clean.isEmpty || clean == original {
                    notes.speakerRenames.removeValue(forKey: original)
                } else {
                    notes.speakerRenames[original] = clean
                }
                // Clear a single-line override on this line so the meeting-wide rename applies visibly.
                notes.lineSpeakerRenames.removeValue(forKey: String(transcriptOrdinal))
            } else {
                let effectiveGlobal = notes.speakerRenames[original] ?? original
                if clean.isEmpty || clean == effectiveGlobal {
                    notes.lineSpeakerRenames.removeValue(forKey: String(transcriptOrdinal))
                } else {
                    notes.lineSpeakerRenames[String(transcriptOrdinal)] = clean
                }
            }
        }
    }

    func resetSpeaker(original: String, transcriptOrdinal: Int, allInMeeting: Bool, in doc: MinutesDocument) {
        mutate(doc: doc) { notes in
            if allInMeeting {
                notes.speakerRenames.removeValue(forKey: original)
            }
            notes.lineSpeakerRenames.removeValue(forKey: String(transcriptOrdinal))
        }
    }

    // MARK: - Queries & Attention

    /// All resolved tasks for a meeting, with both their entry index and task ordinal.
    func resolvedTasks(in doc: MinutesDocument) -> [ResolvedTask] {
        cached(doc, \.tasks) {
            doc.tasks.enumerated().map { ordinal, item in
                (ordinal, item.index, item.task, resolvedTask(ordinal: ordinal, original: item.task, in: doc))
            }
        }
    }

    /// Unique resolved speaker names in a meeting (useful for autocomplete suggestions).
    func participantSuggestions(in doc: MinutesDocument) -> [String] {
        cached(doc, \.suggestions) { computeSuggestions(in: doc) }
    }

    private func computeSuggestions(in doc: MinutesDocument) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        var transcriptOrdinal = 0
        for entry in doc.entries {
            if case let .transcript(_, speaker, _) = entry.line {
                let name = resolvedSpeaker(transcriptOrdinal: transcriptOrdinal, original: speaker, in: doc)
                transcriptOrdinal += 1
                if !ViewerChecks.isUnnamedVoice(name), seen.insert(name).inserted {
                    names.append(name)
                }
            }
        }
        for item in resolvedTasks(in: doc) {
            if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner), seen.insert(owner).inserted {
                names.append(owner)
            }
        }
        return names
    }

    /// Computes unreviewed status, unnamed voices, and ownerless pending tasks for a meeting.
    func attention(for doc: MinutesDocument) -> MeetingAttention {
        cached(doc, \.attention) { computeAttention(for: doc) }
    }

    private func computeAttention(for doc: MinutesDocument) -> MeetingAttention {
        let n = notes(for: doc)
        var unnamedCounts: [String: Int] = [:]
        var transcriptOrdinal = 0
        for entry in doc.entries {
            if case let .transcript(_, speaker, _) = entry.line {
                let resolved = resolvedSpeaker(transcriptOrdinal: transcriptOrdinal, original: speaker, in: doc)
                transcriptOrdinal += 1
                if ViewerChecks.isUnnamedVoice(resolved) {
                    unnamedCounts[resolved, default: 0] += 1
                }
            }
        }
        let unnamed = unnamedCounts.keys.sorted()
        let ownerless = resolvedTasks(in: doc)
            .filter { !$0.task.done && ViewerChecks.isOwnerless($0.task.owner) }
            .map(\.ordinal)
        return MeetingAttention(unreviewed: !n.reviewed, unnamedVoices: unnamed, ownerlessTaskOrdinals: ownerless)
    }

    /// Total pending tasks across all loaded documents.
    func pendingTaskCount(in documents: [MinutesDocument]) -> Int {
        documents.reduce(0) { total, doc in
            total + resolvedTasks(in: doc).filter { !$0.task.done }.count
        }
    }

    /// Entry index of the first transcript line matching a resolved speaker name.
    func firstTranscriptEntry(forSpeaker name: String, in doc: MinutesDocument) -> Int? {
        var transcriptOrdinal = 0
        for (entryIndex, entry) in doc.entries.enumerated() {
            if case let .transcript(_, speaker, _) = entry.line {
                let resolved = resolvedSpeaker(transcriptOrdinal: transcriptOrdinal, original: speaker, in: doc)
                transcriptOrdinal += 1
                if resolved == name { return entryIndex }
            }
        }
        return nil
    }
}
