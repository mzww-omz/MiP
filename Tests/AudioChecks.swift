import AVFoundation
import Foundation

@main struct AudioChecks {
    @MainActor static func main() async throws {
        let audio = PlaybackEngine()
        audio.volume = 0
        var effects = EffectsSettings()
        var finished = false
        audio.didFinish = { finished = true }
        for path in CommandLine.arguments.dropFirst() {
            try audio.load(URL(fileURLWithPath: path))
            precondition(audio.duration > 1.4)
            try audio.play()
            try await Task.sleep(for: .milliseconds(370))
            audio.pause()
            let pause = audio.position
            precondition(pause > 0.15 && pause < 0.75, "Pause position: \(pause)")
            try await Task.sleep(for: .milliseconds(150))
            precondition(audio.position == pause)
            try audio.play()
            try await Task.sleep(for: .milliseconds(170))
            precondition(audio.position > pause + 0.05, "Resume position: \(audio.position)")
            effects.equalizer.toggle()
            effects.echo.toggle()
            effects.reverb.toggle()
            effects.gains = EffectsSettings.presets[1].gains
            audio.applyEffects(effects)
            audio.seek(to: audio.duration - 0.35)
            finished = false
            try audio.play()
            try await Task.sleep(for: .milliseconds(850))
            precondition(finished, "No completion for \(path)")
            audio.stop()
            precondition(audio.position == 0 && !audio.player.isPlaying)
            audio.unload()
        }
        print("Audio playback, paused resume, seek, completion and effect switching checks passed")
        if let path = CommandLine.arguments.dropFirst().first {
            let url = URL(fileURLWithPath: path)
            let dry = try render(url, settings: EffectsSettings())
            let processed = [
                ("EQ", EffectsSettings(equalizer: true, gains: EffectsSettings.presets[1].gains)),
                ("Echo", EffectsSettings(echo: true)),
                ("Reverb", EffectsSettings(reverb: true))
            ]
            for (name, settings) in processed {
                let wet = try render(url, settings: settings)
                let error = zip(dry, wet).reduce(Float.zero) { $0 + abs($1.0 - $1.1) }
                precondition(error > 1, "\(name) did not change the rendered signal")
                precondition(wet.allSatisfy { $0.isFinite && abs($0) <= 1 }, "\(name) produced invalid or clipped samples")
            }
            print("EQ, echo and reverb each change the engine’s offline-rendered audio")
        }
    }

    @MainActor private static func render(_ url: URL, settings: EffectsSettings) throws -> [Float] {
        let audio = PlaybackEngine()
        let engine = audio.engine
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024) else {
            preconditionFailure("Unable to allocate the PCM test buffer")
        }
        try audio.load(url)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        audio.applyEffects(settings)
        try audio.play()
        var samples: [Float] = []
        for _ in 0..<55 {
            guard try engine.renderOffline(1024, to: buffer) == .success,
                  let channel = buffer.floatChannelData?.pointee else {
                preconditionFailure("Failed to render PCM")
            }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        audio.unload()
        return samples
    }
}
