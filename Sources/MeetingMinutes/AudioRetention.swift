import Foundation

/// Deletes kept meeting audio older than the limit chosen in the menu ("Delete Kept Audio After").
/// Only `.m4a` files in the Audio folder are touched; the minutes themselves are never deleted.
enum AudioRetention {
    static let choices = [0, 30, 60, 90]

    /// Removes old audio now. Returns the names removed.
    @discardableResult
    static func apply(days: Int = Settings.shared.keepAudioDays, now: Date = Date(), folder: URL = Paths.audioArchiveFolder) -> [String] {
        guard days > 0,
              let files = try? FileManager.default.contentsOfDirectory(
                  at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])
        else { return [] }
        let limit = now.addingTimeInterval(-Double(days) * 86_400)
        var removed: [String] = []
        for file in files where file.pathExtension.lowercased() == "m4a" {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true, let date = values.contentModificationDate, date < limit
            else { continue }
            do {
                try FileManager.default.removeItem(at: file)
                removed.append(file.lastPathComponent)
            } catch {
                Log.error("Could not delete old audio \(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !removed.isEmpty {
            Log.info("Deleted \(removed.count) kept audio file(s) older than \(days) days: \(removed.joined(separator: ", ")).")
        }
        return removed
    }
}
