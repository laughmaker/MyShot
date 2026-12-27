import Foundation

/// Keep interrupted sessions on a persistent volume. Only clean up files created by this recorder.
struct RecordingDrafts {
    let root: URL
    init(in parent: URL = Preferences().folder.deletingLastPathComponent()) {
        root = parent.appendingPathComponent("RecordingDrafts", isDirectory: true)
    }
    func prepare() throws -> URL {
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return root
    }
    func begin() throws -> URL {
        let folder = try prepare().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }
    func discardCompleted(_ folder: URL) {
        let fm = FileManager.default
        guard UUID(uuidString: folder.lastPathComponent) != nil,
            folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
            folder.resolvingSymlinksInPath().deletingLastPathComponent() == root.resolvingSymlinksInPath(),
            (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
            let names = try? fm.contentsOfDirectory(atPath: folder.path)
        else { return }
        let produced: Set<String> = [
            "screen.mp4", "system.m4a", "system.mov", "microphone.m4a", "microphone.caf", "microphone.mov",
            "mixed.m4a", "mixed.mp4", "output.gif", "output.mp4", "output.m4a", "output.wav", "output.aiff",
        ]
        for name in names where produced.contains(name) {
            let child = folder.appendingPathComponent(name)
            guard (try? child.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            try? fm.removeItem(at: child)
        }
        // rmdir fails if anything else was added to the session folder.
        _ = folder.withUnsafeFileSystemRepresentation { path in path.map { rmdir($0) } }
    }
    static func remaining(seconds: Double, bytes: Int64, available: Int64) -> Double? {
        guard seconds >= 10, seconds.isFinite, bytes > 0, available >= 0 else { return nil }
        return seconds * Double(available) / Double(bytes)
    }
    func remaining(seconds: Double, files: [URL]) -> Double? {
        guard
            let available = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage
        else { return nil }
        let written = files.reduce(Int64(0)) { count, file in
            count + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return Self.remaining(seconds: seconds, bytes: written, available: available)
    }
}
