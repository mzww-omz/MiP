import AVFoundation
import Foundation

struct EffectsSettings: Codable, Equatable {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let presets: [(name: String, gains: [Float])] = [
        ("Flat", Array(repeating: 0, count: 10)),
        ("Bass Boost", [5, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Vocal", [-3, -2, -1, 0, 2, 3, 4, 2, 0, -1]),
        ("Treble", [-2, -2, -1, 0, 0, 1, 2, 3, 4, 5]),
        ("Soft", [1, 1, 0, 0, 0, 0, -1, -2, -3, -4])
    ]

    enum Space: String, Codable, CaseIterable, Identifiable {
        case room = "Small Room", chamber = "Medium Chamber", hall = "Large Hall", plate = "Plate"
        var id: Self { self }
        var preset: AVAudioUnitReverbPreset {
            switch self {
            case .room: .smallRoom
            case .chamber: .mediumChamber
            case .hall: .largeHall
            case .plate: .plate
            }
        }
    }

    var equalizer = false
    var gains: [Float] = Array(repeating: 0, count: frequencies.count)
    var echo = false
    var delay = 0.25
    var feedback: Float = 22
    var echoMix: Float = 18
    var reverb = false
    var space = Space.room
    var reverbMix: Float = 20

    var isEnabled: Bool { equalizer || echo || reverb }

    static func restore(_ data: Data?) -> Self {
        guard let data, var saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.gains.count == frequencies.count else { return Self() }
        saved.gains = saved.gains.map { min(9, max(-9, $0)) }
        saved.delay = min(1, max(0.04, saved.delay))
        saved.feedback = min(55, max(0, saved.feedback))
        saved.echoMix = min(55, max(0, saved.echoMix))
        saved.reverbMix = min(55, max(0, saved.reverbMix))
        return saved
    }
}

final class AudioEffects {
    private let eq = AVAudioUnitEQ(numberOfBands: EffectsSettings.frequencies.count)
    private let delay = AVAudioUnitDelay()
    private let reverb = AVAudioUnitReverb()
    private var lastSpace: EffectsSettings.Space?

    var nodes: [AVAudioNode] { [eq, delay, reverb] }

    init() {
        for (band, frequency) in zip(eq.bands, EffectsSettings.frequencies) {
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 0.8
            band.bypass = false
        }
        delay.lowPassCutoff = 6800
    }

    func apply(_ settings: EffectsSettings) {
        // Reserve headroom for positive bands and overlapping echoes.
        let boost = settings.equalizer ? max(0, settings.gains.max() ?? 0) : 0
        let fxHeadroom: Float = (boost > 0 ? 2 : 0) + (settings.echo ? 4 : 0) + (settings.reverb ? 2 : 0)
        eq.globalGain = min(eq.globalGain, -boost - fxHeadroom)
        for (band, gain) in zip(eq.bands, settings.gains) {
            band.gain = settings.equalizer ? gain : 0
        }
        delay.delayTime = settings.delay
        delay.feedback = settings.echo ? settings.feedback : 0
        delay.wetDryMix = settings.echo ? settings.echoMix : 0
        if lastSpace != settings.space {
            reverb.wetDryMix = 0
            reverb.loadFactoryPreset(settings.space.preset)
            lastSpace = settings.space
        }
        reverb.wetDryMix = settings.reverb ? settings.reverbMix : 0
        eq.globalGain = -boost - fxHeadroom
    }
}
