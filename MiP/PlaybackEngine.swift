import AVFoundation

@MainActor final class PlaybackEngine {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    private let input = AVAudioMixerNode()
    private let effects = AudioEffects()
    private var graphReady = false
    private var file: AVAudioFile?
    private var startFrame: AVAudioFramePosition = 0
    private var generation = 0
    private var scheduled = false
    private var pausedPosition: Double = 0
    var didFinish: (() -> Void)?

    init() {
        engine.attach(player)
        engine.attach(input)
        effects.nodes.forEach { engine.attach($0) }
    }

    var duration: Double {
        guard let file else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    var position: Double {
        guard player.isPlaying, let file, let time = player.lastRenderTime,
              let rendered = player.playerTime(forNodeTime: time) else { return pausedPosition }
        return min(duration, max(pausedPosition, Double(startFrame + rendered.sampleTime) / file.processingFormat.sampleRate))
    }

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    func applyEffects(_ settings: EffectsSettings) { effects.apply(settings) }

    private func connect(_ source: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat?) throws {
        if #available(macOS 27.0, *) {
            try engine.connectNode(source, to: destination, format: format)
        } else {
            engine.connect(source, to: destination, format: format)
        }
    }

    func load(_ url: URL) throws {
        unload()
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.processingFormat.sampleRate > 0,
              (1...8).contains(file.processingFormat.channelCount) else { throw AudioFailure.empty }
        if !graphReady {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)
            let chain = [input] + effects.nodes + [engine.mainMixerNode]
            for (source, destination) in zip(chain, chain.dropFirst()) {
                try connect(source, to: destination, format: format)
            }
            graphReady = true
        }
        try connect(player, to: input, format: file.processingFormat)
        self.file = file
    }

    func play() throws {
        guard file != nil else { return }
        if !engine.isRunning { try engine.start() }
        if !scheduled { schedule(at: pausedPosition) }
        if #available(macOS 27.0, *) { try player.playAudio(at: nil) }
        else { player.play() }
    }

    func pause() {
        pausedPosition = position
        player.pause()
    }

    func stop() {
        seek(to: 0)
        engine.stop()
        engine.reset()
    }

    func unload() {
        stop()
        engine.disconnectNodeOutput(player)
        file = nil
    }

    func seek(to seconds: Double) {
        generation += 1
        player.stop()
        scheduled = false
        pausedPosition = min(max(0, seconds), duration)
    }

    private func schedule(at seconds: Double) {
        guard let file else { return }
        generation += 1
        let token = generation
        startFrame = min(file.length - 1, AVAudioFramePosition(seconds * file.processingFormat.sampleRate))
        var frame = startFrame
        while frame < file.length {
            let count = AVAudioFrameCount(min(file.length - frame, Int64(UInt32.max)))
            let last = frame + Int64(count) == file.length
            player.scheduleSegment(file, startingFrame: frame, frameCount: count, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard last else { return }
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.scheduled = false
                    self.pausedPosition = self.duration
                    self.didFinish?()
                }
            }
            frame += Int64(count)
        }
        scheduled = true
    }

    enum AudioFailure: LocalizedError {
        case empty
        var errorDescription: String? { "The file has no playable audio frames or uses an unsupported channel layout." }
    }
}
