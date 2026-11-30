import SwiftUI

struct QueueView: View {
    let player: PlayerState
    @State private var showsLibrary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(showsLibrary ? "Library" : "Queue").font(.headline)
                Spacer()
                Button(showsLibrary ? "Show Queue" : "Show Library") { showsLibrary.toggle() }
                    .disabled(!showsLibrary && player.queue.library.isEmpty)
                if !showsLibrary {
                    Button("Rebuild Queue", action: player.restartQueue)
                        .disabled(player.folderName == nil && player.queue.library.isEmpty)
                }
            }
            if let current = player.queue.current {
                VStack(alignment: .leading, spacing: 5) {
                    Label(player.title, systemImage: player.transport == .playing ? "waveform" : "music.note")
                        .fontWeight(.medium).lineLimit(1)
                        .help(current.helpText)
                    PlaybackSeekBar(player: player)
                        .id(current.id)
                }
            }
            if player.queue.current != nil { Divider() }
            if showsLibrary {
                if player.queue.library.isEmpty {
                    Text("No tracks in the library").foregroundStyle(.secondary)
                } else {
                    trackList(count: player.queue.library.count) {
                        ForEach(player.queue.library, id: \.self) { item in
                            HStack(spacing: 9) {
                                QueueTrackButton(player: player, item: item) { player.selectFromLibrary(item) }
                                rowButton("text.line.first.and.arrowtriangle.forward", "Play next") {
                                    player.enqueueNext(item)
                                }
                                .disabled(item == player.queue.current)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            } else if player.queue.current != nil || !player.queue.upcoming.isEmpty {
                Text("Up Next").font(.subheadline.weight(.semibold))
                if player.queue.upcoming.isEmpty {
                    Text(player.canAdvance ? "Repeat All starts a new cycle" : "No upcoming tracks")
                        .foregroundStyle(.secondary).padding(.vertical, 5)
                } else {
                    trackList(count: player.queue.upcoming.count) {
                        ForEach(player.queue.upcoming) { entry in
                            HStack(spacing: 9) {
                                QueueTrackButton(player: player, item: entry.item) {
                                    player.select(entry.id)
                                }
                                rowButton("chevron.up", "Move up") { player.move(entry.id, -1) }
                                    .disabled(entry.id == player.queue.upcoming.first?.id)
                                rowButton("chevron.down", "Move down") { player.move(entry.id, 1) }
                                    .disabled(entry.id == player.queue.upcoming.last?.id)
                                rowButton("xmark", "Remove from queue") { player.remove(entry.id) }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            } else {
                Text("Choose a music folder to fill the queue.")
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .padding(15).frame(width: 315)
        .disabled(player.savingMetadata)
    }

    private func trackList<Rows: View>(count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        ScrollView { LazyVStack(spacing: 5, content: rows) }
            .frame(height: min(168, CGFloat(count) * 27))
    }

    private func rowButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 13) }
            .buttonStyle(.borderless).accessibilityLabel(label).help(label)
    }
}

private struct QueueTrackButton: View {
    let player: PlayerState
    let item: Track
    let action: () -> Void
    @State private var title: String?

    var body: some View {
        Button(title ?? item.title, action: action)
            .buttonStyle(.plain).lineLimit(1)
            .help(item.helpText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: item.id) { title = await player.queueTitle(item) }
    }
}
