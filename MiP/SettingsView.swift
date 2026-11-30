import SwiftUI

struct AppearancePreferences: DynamicProperty {
    @AppStorage("ambientArtworkBackground") var ambientArtworkBackground = true
    @AppStorage("artworkTintStrength") var tintStrength = 100.0
    @AppStorage("backgroundTransparency") var transparency = 50.0
}

struct SettingsView: View {
    @Bindable var player: PlayerState
    private var appearance = AppearancePreferences()

    var body: some View {
        TabView {
            equalizer.tabItem { Label("Equalizer", systemImage: "slider.vertical.3") }
            audioFX.tabItem { Label("Audio FX", systemImage: "waveform") }
            appearanceSettings.tabItem { Label("Appearance", systemImage: "paintbrush") }
            discord.tabItem { Label("Discord", systemImage: "person.crop.circle") }
        }
        .scenePadding().frame(width: 440, height: 340)
    }

    private var appearanceSettings: some View {
        Form {
            Toggle("Ambient Artwork Background", isOn: appearance.$ambientArtworkBackground)
            Slider(value: appearance.$tintStrength, in: 0...150, step: 5) {
                Text("Artwork Tint Strength")
            } minimumValueLabel: {
                Text(appearance.tintStrength / 100, format: .percent).monospacedDigit()
            } maximumValueLabel: {
                Text("")
            }
            .accessibilityValue(Text(appearance.tintStrength / 100, format: .percent))
            Slider(value: appearance.$transparency, in: 0...100, step: 5) {
                Text("Background Transparency")
            } minimumValueLabel: {
                Text(appearance.transparency / 100, format: .percent).monospacedDigit()
            } maximumValueLabel: {
                Text("")
            }
            .accessibilityValue(Text(appearance.transparency / 100, format: .percent))
        }
        .padding(.top, 12)
    }

    private var discord: some View {
        @Bindable var presence = player.discord
        return Form {
            Toggle("Discord Rich Presence", isOn: $presence.enabled)
            Text(presence.status)
                .foregroundStyle(.secondary)
            Text("When enabled, Discord can display the song title, artist, album, and playback progress.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var equalizer: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle("Enable Equalizer", isOn: $player.effects.equalizer)
                Spacer()
                Menu("Presets") {
                    ForEach(EffectsSettings.presets, id: \.name) { preset in
                        Button(preset.name) { player.effects.gains = preset.gains }
                    }
                }.fixedSize()
                Button("Reset") { player.effects.gains = EffectsSettings.presets[0].gains }
            }
            HStack(spacing: 3) {
                ForEach(EffectsSettings.frequencies.indices, id: \.self) { index in
                    let frequency = EffectsSettings.frequencies[index]
                    let gain = player.effects.gains[index]
                    VStack(spacing: 8) {
                        Text("\(gain, specifier: "%+.0f")").font(.caption.monospacedDigit())
                        Slider(value: $player.effects.gains[index], in: -9...9, step: 1)
                            .frame(width: 128)
                            .rotationEffect(.degrees(-90))
                            .frame(width: 30, height: 133)
                            .accessibilityLabel("\(Int(frequency)) hertz band")
                            .accessibilityValue("\(Int(gain)) decibels")
                        Text(frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .disabled(!player.effects.equalizer)
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
    }

    private var audioFX: some View {
        Form {
            Section("Echo") {
                Toggle("Enable Echo", isOn: $player.effects.echo)
                Slider(value: $player.effects.delay, in: 0.04...1, step: 0.01) { Text("Delay") } minimumValueLabel: {
                    Text("\(Int((player.effects.delay * 1000).rounded())) ms").monospacedDigit()
                } maximumValueLabel: { Text("") }
                    .disabled(!player.effects.echo)
                percent("Feedback", $player.effects.feedback).disabled(!player.effects.echo)
                percent("Wet Mix", $player.effects.echoMix).disabled(!player.effects.echo)
            }
            Section("Reverb") {
                Toggle("Enable Reverb", isOn: $player.effects.reverb)
                Picker("Preset", selection: $player.effects.space) {
                    ForEach(EffectsSettings.Space.allCases) { Text($0.rawValue).tag($0) }
                }.disabled(!player.effects.reverb)
                percent("Wet Mix", $player.effects.reverbMix).disabled(!player.effects.reverb)
            }
            Button("Reset Audio FX") {
                let equalizer = player.effects.equalizer
                let gains = player.effects.gains
                player.effects = EffectsSettings(equalizer: equalizer, gains: gains)
            }
        }
        .padding(.top, 12)
    }

    private func percent(_ title: String, _ value: Binding<Float>) -> some View {
        Slider(value: value, in: 0...55, step: 1) { Text(title) } minimumValueLabel: {
            Text("\(Int(value.wrappedValue))%").monospacedDigit()
        } maximumValueLabel: { Text("") }
    }
}
