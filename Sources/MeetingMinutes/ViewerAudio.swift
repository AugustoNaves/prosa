import AppKit
import AVFoundation

/// Plays the kept audio of a meeting ("Keep Meeting Audio") from a transcript line: both tracks of the
/// recording (yours and the meeting's, same time zero) started together, so they mix as in the meeting.
@MainActor
final class MinutesAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = MinutesAudioPlayer()

    /// What is playing: the minutes file and the transcript line (entry index) it started from.
    struct Playing: Hashable {
        let document: URL
        let entry: Int
        let time: String
    }

    @Published private(set) var playing: Playing?
    private var players: [AVAudioPlayer] = []

    /// The kept tracks of a minutes file that exist on disk (none when the audio was not kept).
    nonisolated static func tracks(for document: URL) -> [URL] {
        let base = document.deletingPathExtension().lastPathComponent
        let folder = Paths.audioArchiveFolder
        return ["_you", "_meeting"]
            .map { folder.appendingPathComponent(base + $0 + ".m4a") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Plays from the line, or stops if that line is already playing.
    func toggle(document: URL, entry: Int, time: String) {
        let key = Playing(document: document, entry: entry, time: time)
        if playing == key { stop(); return }
        play(key)
    }

    func play(_ key: Playing) {
        stop()
        guard let seconds = MinutesTime.seconds(key.time) else { return }
        // Transcript times are cut to the second: start a moment earlier so the first word is not lost.
        let offset = max(0, Double(seconds) - 0.5)
        let players = Self.tracks(for: key.document).compactMap { url -> AVAudioPlayer? in
            guard let player = try? AVAudioPlayer(contentsOf: url), offset < player.duration else { return nil }
            player.delegate = self
            player.currentTime = offset
            player.prepareToPlay()
            return player
        }
        guard let first = players.first else {
            NSSound.beep()
            return
        }
        // Same start time on the same clock, so the two tracks stay together.
        let start = first.deviceCurrentTime + 0.12
        for player in players { player.play(atTime: start) }
        self.players = players
        playing = key
    }

    func stop() {
        for player in players { player.stop() }
        players = []
        playing = nil
    }

    private func finished(_ id: ObjectIdentifier) {
        players.removeAll { ObjectIdentifier($0) == id }
        if players.isEmpty { playing = nil }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id) }
    }
}
