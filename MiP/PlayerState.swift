import AppKit
import AVFoundation
import Observation

@MainActor @Observable final class PlayerState {
    enum Transport { case stopped, paused, playing }

    private let audio = PlaybackEngine()
    let discord = DiscordPresenceService()
    private let media = MediaControls()
    @ObservationIgnored private var presenceStarted = Date()
    private let settings = UserDefaults.standard
    @ObservationIgnored private var folder: FolderAccess?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var metadataTask: Task<Void, Never>?
    @ObservationIgnored private var loaded: Track?
    @ObservationIgnored private var started = false

    private(set) var queue = PlaybackQueue<Track>()
    private(set) var folderName: String?
    private(set) var metadata = TrackMetadata()
    private(set) var artwork: Artwork?
    private(set) var artworkTint: ArtworkTint?
    private(set) var ambientArtwork: CGImage?
    private(set) var transport = Transport.stopped
    private(set) var scanning = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var libraryMessage: String?
    private(set) var refreshingMetadata = false
    var errorMessage: String?
    var queueShown = false
    var metadataShown = false
    var savingMetadata = false

    var volume: Double {
        didSet {
            let safe = min(1, max(0, volume))
            if safe != volume { volume = safe }
            audio.volume = Float(safe)
            settings.set(safe, forKey: "volume")
        }
    }

    var effects = EffectsSettings.restore(UserDefaults.standard.data(forKey: "effects")) {
        didSet {
            audio.applyEffects(effects)
            if let data = try? JSONEncoder().encode(effects) { settings.set(data, forKey: "effects") }
        }
    }

    var shuffle: Bool {
        get { queue.shuffle }
        set {
            queue.setShuffle(newValue)
            settings.set(newValue, forKey: "shuffle")
        }
    }

    var repeatAll = UserDefaults.standard.bool(forKey: "repeatAll") {
        didSet {
            settings.set(repeatAll, forKey: "repeatAll")
            media.sync(self)
        }
    }

    var canAdvance: Bool { queue.canAdvance(repeating: repeatAll) }

    var title: String {
        queue.current.map { metadata[.title].isEmpty ? $0.title : metadata[.title] } ?? "MiP"
    }

    init() {
        volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.65
        queue.setShuffle(settings.bool(forKey: "shuffle"))
        audio.volume = Float(volume)
        audio.applyEffects(effects)
        audio.didFinish = { [weak self] in self?.advanceAfterPlayback() }
    }

    func run() async {
        if !started {
            started = true
            media.register(for: self)
            restoreFolder()
        }
        while !Task.isCancelled {
            await discord.update(discord.enabled ? presenceActivity : nil)
            try? await Task.sleep(for: discord.enabled ? .milliseconds(150) : .milliseconds(700))
        }
        stop()
        await discord.update(nil)
    }

    private var presenceActivity: DiscordActivity? {
        guard transport != .stopped, queue.current != nil else { return nil }
        return DiscordActivity(title: metadata[.title], artist: metadata[.artist], album: metadata[.album],
                               paused: transport == .paused, startedAt: presenceStarted, duration: duration,
                               pausedPosition: transport == .paused ? position : 0)
    }

    func updatePlaybackPosition() async {
        while transport == .playing && !Task.isCancelled {
            position = audio.position
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func monitorDeviceChanges() async {
        for await _ in NotificationCenter.default.notifications(named: .AVAudioEngineConfigurationChange, object: audio.engine).map({ _ in true }) {
            recoverAudio()
        }
    }

    private func recoverAudio() {
        guard let loaded, transport != .stopped else { return }
        let offset = position
        let playing = transport == .playing
        do {
            try audio.load(loaded.localURL)
            duration = audio.duration
            audio.seek(to: offset)
            position = audio.position
            if playing {
                try audio.play()
                presenceStarted = Date().addingTimeInterval(-position)
            }
        } catch {
            audio.unload()
            transport = .paused
            self.loaded = nil
            duration = 0
            media.sync(self)
            report(error)
        }
    }

    func chooseFolder() {
        guard !metadataShown && !savingMetadata else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Use Folder"
        panel.directoryURL = folder?.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            settings.set(bookmark, forKey: "libraryBookmark")
        } catch {
            report(error)
        }
        setFolder(url)
    }

    private func restoreFolder() {
        guard let bookmark = settings.data(forKey: "libraryBookmark") else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            setFolder(url)
            if stale {
                settings.set(try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil),
                             forKey: "libraryBookmark")
            }
        } catch {
            libraryMessage = "Choose the music folder again to restore access."
            report(error)
        }
    }

    private func setFolder(_ url: URL) {
        scanTask?.cancel()
        watcher?.stop()
        audio.unload()
        loaded = nil
        queue.reset([], shuffled: shuffle)
        showCurrent(loaded: nil, playing: false)
        folder = FolderAccess(url)
        folderName = url.lastPathComponent
        watcher = FolderWatcher(url) { [weak self] in self?.refresh() }
        refresh()
    }

    func refresh() {
        guard let folder else { return }
        scanTask?.cancel()
        scanning = true
        scanTask = Task {
            do {
                let worker = Task.detached(priority: .utility) { try LibraryScan.scan(folder.url) }
                let scan = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { return }
                let current = queue.current
                queue.reconcile(scan.files.map(Track.init(localURL:)), keepCurrent: transport != .stopped)
                if current != queue.current { updateCurrent(play: false) }
                else {
                    if !savingMetadata { refreshMetadata() }
                    media.sync(self)
                }
                libraryMessage = scan.files.isEmpty ? "No supported audio files in this folder." :
                    (scan.unreadable == 0 ? nil : "Some items in this folder could not be read.")
            } catch {
                guard !Task.isCancelled else { return }
                libraryMessage = "The music folder could not be read."
            }
            scanning = false
        }
    }

    func queueTitle(_ item: Track) async -> String {
        guard let folder else { return item.title }
        let tags = await Task.detached(priority: .utility) {
            defer { withExtendedLifetime(folder) {} }
            return await TrackMetadata.read(item.localURL, includeArtwork: false)
        }.value
        return tags[.title].isEmpty ? item.title : tags[.title]
    }

    func togglePlay() {
        if transport == .playing { pause() }
        else { resume() }
    }

    func resume() {
        guard transport != .playing, !savingMetadata, queue.current != nil else { return }
        do {
            try play()
        } catch {
            if !advance(play: true, skippingCurrent: true) {
                stop()
                report(error)
            }
        }
    }

    func pause() {
        guard transport == .playing else { return }
        audio.pause()
        position = audio.position
        transport = .paused
        media.sync(self)
    }

    private func play() throws {
        guard let current = queue.current else { return }
        if loaded != current {
            loaded = nil
            duration = 0
            try audio.load(current.localURL)
            loaded = current
            duration = audio.duration
            if position > 0 { audio.seek(to: position) }
        }
        try audio.play()
        presenceStarted = Date().addingTimeInterval(-position)
        transport = .playing
        media.sync(self)
    }

    func stop() {
        audio.stop()
        transport = .stopped
        position = 0
        media.sync(self)
    }

    func seek(_ seconds: Double) {
        guard queue.current != nil, duration.isFinite, duration > 0, seconds.isFinite else { return }
        let target = min(max(0, seconds), duration)
        guard loaded != nil, target != audio.position else { return }
        audio.seek(to: target)
        position = audio.position
        if transport == .playing {
            do { try play() }
            catch {
                stop()
                report(error)
            }
        } else { media.sync(self) }
    }

    func next() {
        advance(play: transport == .playing)
    }

    func previous() {
        let shouldPlay = transport == .playing
        if !navigate(play: shouldPlay, { $0.previous(accepting: $1) }) { seek(0) }
    }

    func select(_ id: UUID) {
        navigate(play: true) { $0.select(id, accepting: $1) }
    }

    func selectFromLibrary(_ item: Track) {
        if item == queue.current { resume() }
        else { navigate(play: true) { $0.selectFromLibrary(item, accepting: $1) } }
    }

    func enqueueNext(_ item: Track) {
        queue.enqueueNext(item)
        media.sync(self)
    }

    func move(_ id: UUID, _ offset: Int) { queue.move(id, by: offset) }
    func remove(_ id: UUID) { queue.remove(id); media.sync(self) }

    func restartQueue() {
        queue.reset(queue.library, shuffled: shuffle)
        updateCurrent(play: transport == .playing)
    }

    private func advanceAfterPlayback() {
        guard transport == .playing else { return }
        guard !advance(play: true) else { return }
        if transport == .playing { stop() }
        let previous = queue.current
        queue.reconcile(queue.library)
        if previous != queue.current { updateCurrent(play: false) }
    }

    @discardableResult
    private func advance(play shouldPlay: Bool, skippingCurrent: Bool = false) -> Bool {
        let repeating = repeatAll
        return navigate(play: shouldPlay) {
            $0.next(repeating: repeating, skippingCurrent: skippingCurrent, accepting: $1)
        }
    }

    @discardableResult
    private func navigate(play shouldPlay: Bool,
                          _ change: (inout PlaybackQueue<Track>, (Track) -> Bool) -> Track?) -> Bool {
        let audio = audio
        var failure: Error?
        let selected = change(&queue) { item in
            do {
                try audio.load(item.localURL)
                if shouldPlay { try audio.play() }
                return true
            } catch {
                failure = error
                return false
            }
        }
        if let selected {
            showCurrent(loaded: selected, playing: shouldPlay)
            return true
        }
        if let failure {
            audio.unload()
            loaded = nil
            duration = 0
            stop()
            report(failure)
        }
        return false
    }

    private func updateCurrent(play shouldPlay: Bool) {
        guard let current = queue.current else {
            audio.unload()
            showCurrent(loaded: nil, playing: false)
            return
        }
        do {
            try audio.load(current.localURL)
            if shouldPlay { try audio.play() }
            showCurrent(loaded: current, playing: shouldPlay)
        } catch {
            audio.unload()
            showCurrent(loaded: nil, playing: false)
            report(error)
        }
    }

    private func showCurrent(loaded item: Track?, playing: Bool) {
        loaded = item
        duration = item == nil ? 0 : audio.duration
        position = 0
        transport = playing ? .playing : .stopped
        if playing { presenceStarted = Date() }
        metadata = TrackMetadata()
        artwork = nil
        artworkTint = nil
        refreshMetadata()
        media.sync(self)
    }

    func refreshMetadata() {
        metadataTask?.cancel()
        guard let item = queue.current, let folder else {
            artworkTint = nil
            ambientArtwork = nil
            refreshingMetadata = false
            return
        }
        let url = item.localURL
        refreshingMetadata = true
        metadataTask = Task {
            let (tags, cover) = await Task.detached(priority: .utility) {
                let tags = await TrackMetadata.read(url)
                let cover = tags.artwork.flatMap { Artwork.load($0, url: url) }
                withExtendedLifetime(folder) {}
                return (tags, cover)
            }.value
            guard !Task.isCancelled, queue.current == item else { return }
            metadata = tags
            artwork = cover
            artworkTint = cover?.tint
            // Keep the previous wash until the current track's artwork or fallback is confirmed.
            ambientArtwork = cover?.ambientImage
            refreshingMetadata = false
            media.sync(self)
        }
    }

    func saveMetadata(_ draft: TrackMetadata, original: TrackMetadata, url: URL) async throws {
        guard let folder, !savingMetadata, queue.current != nil else {
            throw FLACMetadata.Failure.readOnly
        }
        savingMetadata = true
        defer { savingMetadata = false }
        try await Task.detached(priority: .userInitiated) {
            defer { withExtendedLifetime(folder) {} }
            try FLACMetadata.save(draft, original: original, to: url)
        }.value
        if queue.current?.localURL == url { refreshMetadata() }
    }

    private func report(_ error: Error) { errorMessage = error.localizedDescription }
}
