import Darwin
import Foundation

/// The running session as it would be saved if it ended now. Written now and then,
/// so a crash, a forced quit or a power loss loses at most the time since the last one.
struct SessionCheckpoint: Codable, Equatable {
    static let currentVersion = 1

    var version = Self.currentVersion
    var savedAt: Date
    var summary: SessionSummary
}

/// One small JSON file next to the history. It exists only while a session runs, or
/// after one that didn't end properly.
///
/// The first copy of the app holds a lock until it ends, in any way. A second copy
/// (another build, for example) would otherwise mistake the running session of the
/// first one for a crashed one; without the lock it neither recovers nor writes.
@MainActor
public final class CheckpointStore {
    public let fileURL: URL
    private var lock: Int32

    public init(fileURL: URL) {
        self.fileURL = fileURL
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = fileURL.deletingPathExtension().appendingPathExtension("lock").path
        lock = open(path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    }

    deinit { if lock >= 0 { close(lock) } }

    /// Gives up the lock, as the end of the process does.
    func release() {
        if lock >= 0 { close(lock) }
        lock = -1
    }

    /// ~/Library/Application Support/online.awakeand.app/session.json
    public static func standard() -> CheckpointStore {
        CheckpointStore(fileURL: HistoryStore.standard().fileURL.deletingLastPathComponent().appending(path: "session.json"))
    }

    var isOwner: Bool { lock >= 0 }

    /// Replaces the file in one step: a crash while writing leaves the previous one.
    func save(_ summary: SessionSummary, at date: Date) {
        guard isOwner, let data = try? JSONEncoder().encode(SessionCheckpoint(savedAt: date, summary: summary)) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// The session that didn't end properly, if there is one. A file that can't be
    /// read is set aside as session.unreadable.json: nothing is guessed from it.
    func unfinished() -> SessionSummary? {
        guard isOwner, let data = try? Data(contentsOf: fileURL) else { return nil }
        guard let checkpoint = try? JSONDecoder().decode(SessionCheckpoint.self, from: data),
              checkpoint.version <= SessionCheckpoint.currentVersion else {
            let aside = fileURL.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            return nil
        }
        var summary = checkpoint.summary
        summary.end = checkpoint.savedAt
        // Older versions can't read an unknown end reason and would lose the whole history,
        // so the incomplete end is a separate, optional field.
        summary.endReason = .quit
        summary.isIncomplete = true
        return summary
    }

    func clear() {
        if isOwner { try? FileManager.default.removeItem(at: fileURL) }
    }
}
