import Foundation
import FluidAudio

/// Tells the people in the meeting track apart by their voices (speaker diarization), on this Mac.
///
/// Uses pyannote Community-1 converted to Core ML (FluidAudio, Apache-2.0; models CC-BY-4.0).
/// The models (about 22 MB) are downloaded once from Hugging Face, the first time they are
/// needed, into ~/Library/Application Support/FluidAudio. The audio never leaves the Mac.
enum VoiceSeparation {
    /// Loads (and, the first time, downloads) the models once, even when both tracks ask together:
    /// two downloads into the same folder would get in each other's way.
    private actor Models {
        static let shared = Models()
        private var loading: Task<OfflineDiarizerModels, Error>?

        func load() async throws -> OfflineDiarizerModels {
            if let loading { return try await loading.value }
            let task = Task { try await OfflineDiarizerModels.load() }
            loading = task
            // Not kept after use: the models are only needed while a meeting is processed.
            defer { loading = nil }
            return try await task.value
        }
    }

    /// The voices of one track: who spoke when, and what each voice sounds like.
    struct Track {
        let turns: [VoiceTurn]
        /// One voice print per person (same numbers as in `turns`).
        let prints: [Int: [Float]]
    }

    /// Who spoke when in an audio file, people numbered from 1 in order of first appearance.
    /// Returns nil when it could not run (no models and no internet, or no speech in the file).
    static func voices(in fileURL: URL, track: String) async -> Track? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let started = Date()
        do {
            let manager = OfflineDiarizerManager()
            manager.initialize(models: try await Models.shared.load())
            let result = try await manager.process(fileURL)
            let segments = result.segments.map { (start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds), speaker: $0.speakerId) }
            let turns = number(segments)
            var prints: [Int: [Float]] = [:]
            for segment in segments {
                guard let turn = turns.first(where: { $0.start == segment.start && $0.end == segment.end }),
                      prints[turn.person] == nil, let voice = result.speakerDatabase?[segment.speaker] else { continue }
                prints[turn.person] = voice
            }
            let people = Set(turns.map(\.person)).count
            Log.info(String(format: "Voices: %d %@ told apart in the %@ track in %.0f s.", people, people == 1 ? "person" : "people", track, Date().timeIntervalSince(started)))
            return Track(turns: turns, prints: prints)
        } catch {
            Log.error("Voices: could not tell the speakers apart in the \(track) track (\(error.localizedDescription)).")
            return nil
        }
    }

    /// How alike two voice prints are (cosine, up to 1).
    static func likeness(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in a.indices { dot += Double(a[i] * b[i]); na += Double(a[i] * a[i]); nb += Double(b[i] * b[i]) }
        return na > 0 && nb > 0 ? dot / (na * nb).squareRoot() : 0
    }

    /// Microphone voices that are also in the meeting track (microphone person → meeting person).
    ///
    /// It happens when you are in a room whose sound reaches the call through another computer, or
    /// when the call plays on speakers: the microphone then hears the same people again. Both must
    /// hold: the voices sound alike, and they speak at the same moments. A voice can sound quite
    /// different through two microphones, so less likeness is enough when the timing leaves no
    /// doubt: your own voice on headphones coincides with someone in the call only 3–5% of its time.
    static func alsoInMeeting(microphone: Track, meeting: Track) -> [Int: Int] {
        var matches: [Int: Int] = [:]
        for (person, print) in microphone.prints {
            let mine = microphone.turns.filter { $0.person == person }
            let total = mine.reduce(0) { $0 + $1.end - $1.start }
            guard total > 0 else { continue }
            let candidates = meeting.prints.map { other -> (person: Int, likeness: Double, shared: Double) in
                let theirs = meeting.turns.filter { $0.person == other.key }
                let shared = mine.reduce(0.0) { sum, a in
                    sum + theirs.reduce(0.0) { $0 + max(0, min(a.end, $1.end) - max(a.start, $1.start)) }
                }
                return (other.key, likeness(print, other.value), shared / total)
            }
            let accepted = candidates.filter { isSamePerson(likeness: $0.likeness, shared: $0.shared) }
            if let best = accepted.max(by: { $0.shared < $1.shared }) { matches[person] = best.person }
        }
        return matches
    }

    /// Alike (0.6) and together half the time, or less alike (0.4) but together most of the time.
    static func isSamePerson(likeness: Double, shared: Double) -> Bool {
        (likeness >= 0.6 && shared >= 0.5) || (likeness >= 0.4 && shared >= 0.7)
    }

    /// Renumbers the speakers 1, 2, 3… in the order they first speak, and sorts the turns.
    static func number(_ segments: [(start: Double, end: Double, speaker: String)]) -> [VoiceTurn] {
        let sorted = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var numbers: [String: Int] = [:]
        return sorted.map { segment in
            if numbers[segment.speaker] == nil { numbers[segment.speaker] = numbers.count + 1 }
            return VoiceTurn(start: segment.start, end: segment.end, person: numbers[segment.speaker]!)
        }
    }
}
