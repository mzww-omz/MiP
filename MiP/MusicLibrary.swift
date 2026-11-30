import AppKit
import CoreServices

struct Track: Identifiable, Hashable, Sendable {
    let id: String
    let localURL: URL

    init(localURL: URL) {
        self.id = "local:\(localURL.path)"
        self.localURL = localURL
    }

    var title: String { localURL.deletingPathExtension().lastPathComponent }
    var helpText: String { localURL.path }

    static func == (lhs: Track, rhs: Track) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct LibraryScan: Sendable {
    let files: [URL]
    let unreadable: Int

    nonisolated static func scan(_ root: URL) throws -> Self {
        let manager = FileManager.default
        _ = try manager.contentsOfDirectory(atPath: root.path)
        var unreadable = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isReadableKey]
        let supported = Set(["mp3", "m4a", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "mp4"])
        var files: [URL] = []
        let contents = manager.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) { _, _ in
            unreadable += 1
            return true
        }
        while let url = contents?.nextObject() as? URL {
            try Task.checkCancellation()
            guard supported.contains(url.pathExtension.lowercased()) else { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isReadable == true else {
                unreadable += 1
                continue
            }
            if values.isRegularFile == true, values.isSymbolicLink != true { files.append(url) }
        }
        files.sort {
            let order = $0.path.localizedStandardCompare($1.path)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
        return Self(files: files, unreadable: unreadable)
    }
}

final class FolderAccess: Sendable {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

@MainActor final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor @Sendable () -> Void

    init(_ url: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }, &context, [url.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    isolated deinit { stop() }
}
