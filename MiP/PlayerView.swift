import SwiftUI

struct PlayerView: View {
    @Bindable var player: PlayerState
    @State private var volumeShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Color.clear.frame(width: 65, height: 20).accessibilityHidden(true)
                Spacer()
                if let folder = player.folderName {
                    Text(folder).lineLimit(1).truncationMode(.middle)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if player.scanning { ProgressView().controlSize(.mini).accessibilityLabel("Scanning music folder") }
                Menu {
                    Button("Choose Music Folder…", action: player.chooseFolder)
                    Button("Refresh Library", action: player.refresh).disabled(player.folderName == nil)
                    Button("Edit Metadata…") { player.metadataShown = true }
                        .disabled(player.queue.current == nil || player.refreshingMetadata)
                    Divider()
                    Button("Stop", action: player.stop).disabled(player.transport == .stopped)
                    SettingsLink { Text("Settings…") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Player options")
                .help("Player options")
            }
            .padding(.trailing, 2)
            HStack(spacing: 12) {
                cover
                VStack(alignment: .leading, spacing: 4) {
                    MarqueeText(text: player.title).font(.system(size: 16, weight: .semibold))
                        .help(player.title)
                    if player.queue.current != nil {
                        let artist = player.metadata[.artist].isEmpty ? "Unknown artist" : player.metadata[.artist]
                        MarqueeText(text: artist)
                            .foregroundStyle(.secondary)
                            .help(artist)
                        if !player.metadata[.album].isEmpty {
                            Text(player.metadata[.album]).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else if let message = player.libraryMessage {
                        Text(message).foregroundStyle(.secondary).font(.caption)
                    } else {
                        Button("Choose Music Folder…", action: player.chooseFolder).controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 7) {
                    icon("backward.fill", "Previous track", action: player.previous).disabled(player.queue.current == nil)
                    Button(action: player.togglePlay) {
                        Image(systemName: player.transport == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold)).frame(width: 18, height: 20)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.blue)
                    .disabled(player.queue.current == nil || player.savingMetadata)
                    .accessibilityLabel(player.transport == .playing ? "Pause" : "Play")
                    .help(player.transport == .playing ? "Pause (Space)" : "Play (Space)")
                    icon("forward.fill", "Next track", action: player.next).disabled(!player.canAdvance)
                    Spacer(minLength: 2)
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 13, weight: player.shuffle ? .bold : .medium))
                            .foregroundStyle(player.shuffle ? Color.accentColor : Color.secondary)
                            .frame(width: 16, height: 18)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Shuffle")
                    .accessibilityValue(player.shuffle ? "On" : "Off")
                    .help(player.shuffle ? "Turn shuffle off" : "Turn shuffle on")
                    icon("list.bullet", "Playback queue") { player.queueShown.toggle() }
                        .popover(isPresented: $player.queueShown, arrowEdge: .bottom) {
                            QueueView(player: player)
                        }
                }
                .controlSize(.large)
            }
            HStack(spacing: 8) {
                PlaybackSeekBar(player: player)
                    .id(player.queue.current)
                icon(volumeSymbol, "Volume") { volumeShown.toggle() }
                    .controlSize(.large)
                    .buttonBorderShape(.circle)
                    .accessibilityValue(volumePercent)
                    .popover(isPresented: $volumeShown, arrowEdge: .bottom) {
                        HStack(spacing: 10) {
                            Slider(value: $player.volume, in: 0...1)
                                .accessibilityLabel("Volume")
                                .accessibilityValue(volumePercent)
                            Text(volumePercent)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .controlSize(.small)
                        .padding(15)
                        .frame(width: 220)
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(minWidth: 320, idealWidth: 340, maxWidth: 460, minHeight: 190, maxHeight: 190)
        .background { PlayerBackground(tint: player.artworkTint, ambientArtwork: player.ambientArtwork) }
        .containerBackground(.clear, for: .window)
        .background(PlayerKeys(player: player))
        .alert("MiP", isPresented: Binding(get: { player.errorMessage != nil },
                                         set: { if !$0 { player.errorMessage = nil } })) {
            Button("OK", role: .cancel) { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .sheet(isPresented: $player.metadataShown) { MetadataEditor(player: player) }
    }

    private var volumePercent: String { player.volume.formatted(.percent.precision(.fractionLength(0))) }

    private var volumeSymbol: String {
        switch player.volume {
        case 0: "speaker.slash"
        case ..<(1.0 / 3): "speaker.wave.1"
        case ..<(2.0 / 3): "speaker.wave.2"
        default: "speaker.wave.3"
        }
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.07))
            if let artwork = player.artwork {
                Image(decorative: artwork.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: 21)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 58, height: 58)
        .clipShape(.rect(cornerRadius: 9))
        .accessibilityHidden(true)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 16, height: 18)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct MarqueeText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            if reduceMotion {
                Text(text).lineLimit(1)
            } else {
                Text(text).lineLimit(1).hidden()
                    .overlay(alignment: .leading) { ScrollingText(text: text).id(text) }
                    .clipped()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct ScrollingText: View {
    let text: String
    @State private var textWidth: CGFloat = 0
    @State private var start = Date.now

    var body: some View {
        let gap: CGFloat = 24
        let distance = textWidth + gap
        let speed = 30.0
        let pause = 1.0

        TimelineView(.animation) { context in
            let elapsed = max(0, context.date.timeIntervalSince(start))
            let position = elapsed.truncatingRemainder(dividingBy: pause + distance / speed)
            HStack(spacing: gap) {
                Text(text).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
                Text(text)
            }
            .lineLimit(1)
            .fixedSize()
            .offset(x: -max(0, position - pause) * speed)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct PlayerBackground: View {
    let tint: ArtworkTint?
    let ambientArtwork: CGImage?
    private var appearance = AppearancePreferences()
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let transparency = min(100, max(0, appearance.transparency))
        let tintStrength = min(150, max(0, appearance.tintStrength)) / 100

        ZStack {
            Rectangle().fill(.background)
                .opacity(reduceTransparency ? 1 : max(0, 1 - transparency / 50))
            if !reduceTransparency {
                // Keep the original material at the midpoint and retain some glass at the maximum.
                Rectangle().fill(.regularMaterial)
                    .opacity(1 - max(0, (transparency - 50) / 50) * 0.45)
            }

            if appearance.ambientArtworkBackground {
                AmbientArtworkBackground(image: ambientArtwork)
                    .opacity(min(0.55, 0.43 * tintStrength) * (reduceTransparency ? 1 : 1 - transparency / 160))
            } else if !reduceTransparency {
                let offsets = tint ?? .neutral
                TintGradient(red: offsets.red, green: offsets.green, blue: offsets.blue,
                             strength: tint == nil ? 0 : tintStrength, dark: colorScheme == .dark)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: tint)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@Animatable
private struct TintGradient: View {
    var red: Double
    var green: Double
    var blue: Double
    var strength: Double
    @AnimatableIgnored var dark: Bool

    var body: some View {
        let base = dark ? 0.30 : 0.76
        let color = Color(red: base + red, green: base + green, blue: base + blue)
        RadialGradient(colors: [color, color.opacity(0)], center: UnitPoint(x: 0.23, y: 0.32),
                       startRadius: 64, endRadius: 390)
            .opacity(strength * (dark ? 0.36 : 0.32))
    }
}

struct PlaybackSeekBar: View {
    let player: PlayerState
    @State private var edit: (start: Double, position: Double)?

    private var elapsed: Double { edit?.position ?? player.position }

    var body: some View {
        let duration = player.duration
        let available = duration.isFinite && duration > 0
        let total = available ? time(duration) : "–:––"

        HStack(spacing: 8) {
            Text(total).hidden()
                .overlay(alignment: .leading) { Text(time(available ? elapsed : 0)) }
                .accessibilityHidden(true)
            Slider(value: Binding(get: { available ? elapsed : 0 }, set: { seconds in
                if edit != nil { edit?.position = seconds }
                else { player.seek(seconds) }
            }), in: 0...(available ? duration : 1), onEditingChanged: { editing in
                if editing {
                    let position = player.position
                    edit = (start: position, position: position)
                } else {
                    if let edit, edit.position != edit.start { player.seek(edit.position) }
                    edit = nil
                }
            })
            .controlSize(.mini)
            .tint(.white)
            .disabled(!available || player.savingMetadata)
            .accessibilityLabel("Playback position")
            .accessibilityValue(available ? "\(time(elapsed)) of \(total)" : "Duration unavailable")
            Text(total).accessibilityHidden(true)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded(.down))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }
}

private struct PlayerKeys: NSViewRepresentable {
    let player: PlayerState

    func makeNSView(context: Context) -> KeyView { KeyView(player: player) }
    func updateNSView(_ nsView: KeyView, context: Context) {}

    final class KeyView: NSView {
        private var monitor: Any?
        init(player: PlayerState) {
            super.init(frame: .zero)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak player] event in
                guard let player, let window = self?.window, event.window === window,
                      window.attachedSheet == nil, !(window.firstResponder is NSTextView),
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
                switch event.keyCode {
                case 123: if !event.isARepeat { player.previous() }
                case 124: if !event.isARepeat { player.next() }
                case 49: if !event.isARepeat { player.togglePlay() }
                case 126: if !event.isARepeat { player.volume += 0.05 }
                case 125: if !event.isARepeat { player.volume -= 0.05 }
                default: return event
                }
                return nil
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
