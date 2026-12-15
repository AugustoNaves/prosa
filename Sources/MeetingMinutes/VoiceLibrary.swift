import Foundation

/// Voices remembered by name between meetings ("Voice Library" in the menu, off by default).
///
/// When the minutes name a voice of the meeting track ("Pessoa 2 → Ana"), its voice print is kept
/// in Application Support, on this Mac only. In the next meetings, each voice is compared with the
/// library and the closest name is suggested to the AI that writes the minutes, which still
/// follows the conversation when it says otherwise. A voice print identifies a person (biometric
/// data under the LGPD), so the person turning this on is asked to tell the others first.
final class VoiceLibrary: @unchecked Sendable {
    static let shared = VoiceLibrary()

    struct Voice: Codable {
        var name: String
        /// Running average of the voice prints seen for this person.
        var print: [Float]
        var meetings: Int
        var updated: Date
    }

    /// How alike a voice must be to a remembered one to suggest its name (cosine). Measured on
    /// recorded meetings: see `VoiceSeparation.likeness` and the README.
    static let suggestThreshold = 0.7

    private let lock = NSLock()
    private var voices: [Voice] = []
    private var loaded = false

    var fileURL: URL { Paths.appSupport.appendingPathComponent("voices.json") }

    var names: [String] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        return voices.map(\.name).sorted()
    }

    /// The remembered name each meeting voice most likely is (person number → name, likeness).
    func suggestions(for track: VoiceSeparation.Track) -> [Int: (name: String, likeness: Double)] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        guard !voices.isEmpty else { return [:] }
        var result: [Int: (String, Double)] = [:]
        for (person, print) in track.prints {
            let scored = voices.map { ($0.name, VoiceSeparation.likeness(print, $0.print)) }.sorted { $0.1 > $1.1 }
            guard let best = scored.first, best.1 >= Self.suggestThreshold else { continue }
            // Two remembered people almost equally close: too uncertain to suggest.
            if scored.count > 1, best.1 - scored[1].1 < 0.05 { continue }
            result[person] = best
        }
        // One name for one voice only: if two voices point to the same name, keep the closer one.
        var byName: [String: (Int, Double)] = [:]
        for (person, match) in result where (byName[match.0]?.1 ?? -1) < match.1 { byName[match.0] = (person, match.1) }
        return Dictionary(uniqueKeysWithValues: byName.map { ($0.value.0, (name: $0.key, likeness: $0.value.1)) })
    }

    /// Remembers the voices the minutes named. `label` is the transcript label ("Pessoa 2"),
    /// `personLabel` turns a person number into that label.
    @discardableResult
    func learn(from speakers: [Minutes.SpeakerName], track: VoiceSeparation.Track, personLabel: (Int) -> String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        var learned: [String] = []
        for (person, print) in track.prints {
            let label = personLabel(person)
            guard let name = speakers.first(where: { $0.label.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) == label })?.name
                .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count <= 40 else { continue }
            if let index = voices.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                var voice = voices[index]
                let weight = Float(min(voice.meetings, 9))
                voice.print = zip(voice.print, print).map { ($0 * weight + $1) / (weight + 1) }
                voice.meetings += 1
                voice.updated = Date()
                voices[index] = voice
            } else {
                voices.append(Voice(name: name, print: print, meetings: 1, updated: Date()))
            }
            learned.append(name)
        }
        guard !learned.isEmpty else { return [] }
        save()
        Log.info("Voice library: remembered \(learned.joined(separator: ", ")).")
        return learned
    }

    /// Forgets one person's voice (from the menu).
    func forget(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        voices.removeAll { $0.name == name }
        if voices.isEmpty { try? FileManager.default.removeItem(at: fileURL) } else { save() }
        Log.info("Voice library: forgot one voice.")
    }

    func forgetAll() {
        lock.lock(); defer { lock.unlock() }
        voices = []
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
        Log.info("Voice library: all voices forgotten.")
    }

    /// The suggestions written for the AI that names the speakers.
    static func promptNote(_ suggestions: [Int: (name: String, likeness: Double)], personLabel: (Int) -> String) -> String? {
        guard !suggestions.isEmpty else { return nil }
        let list = suggestions.sorted { $0.key < $1.key }
            .map { "[\(personLabel($0.key))] sounds like \($0.value.name) (voice likeness \(String(format: "%.2f", $0.value.likeness)))" }
            .joined(separator: "; ")
        return "Voices recognized from earlier meetings (a hint, not proof): \(list). Use these names unless the conversation clearly shows otherwise."
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        voices = (try? decoder.decode([Voice].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try Paths.ensure(Paths.appSupport)
            let data = try encoder.encode(voices)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            Log.error("Voice library: could not save (\(error.localizedDescription)).")
        }
    }
}
