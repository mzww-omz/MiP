import SwiftUI
import UniformTypeIdentifiers

struct MetadataEditor: View {
    @Environment(\.dismiss) private var dismiss
    let player: PlayerState
    @State private var url: URL?
    @State private var original: TrackMetadata
    @State private var writable: Bool
    @State private var draft: TrackMetadata
    @State private var error: String?

    init(player: PlayerState) {
        self.player = player
        let url = player.queue.current?.localURL
        let metadata = player.metadata
        _url = State(initialValue: url)
        _original = State(initialValue: metadata)
        _writable = State(initialValue: url?.pathExtension.lowercased() == "flac" &&
            url.flatMap { try? $0.resourceValues(forKeys: [.isWritableKey]).isWritable } == true)
        _draft = State(initialValue: metadata)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Track Metadata").font(.title2.weight(.semibold))
            Text(url?.lastPathComponent ?? "").lineLimit(1).foregroundStyle(.secondary)
            Form {
                ForEach(TrackMetadata.Field.allCases) { field in
                    TextField(field.rawValue, text: Binding(get: { draft[field] }, set: { draft[field] = $0 }))
                        .disabled(!writable || player.savingMetadata)
                }
            }
            HStack(spacing: 12) {
                Group {
                    if let bytes = draft.artwork, let image = NSImage(data: bytes) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 55, height: 55)
                .background(.primary.opacity(0.07), in: .rect(cornerRadius: 6))
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityLabel("Album artwork")
                VStack(alignment: .leading, spacing: 6) {
                    Button("Choose Artwork…", action: chooseArtwork)
                    Button("Remove Artwork") { draft.artwork = nil }.disabled(draft.artwork == nil)
                }
                .disabled(!writable || player.savingMetadata)
            }
            if !writable {
                Text("Read-only. MiP can save tags and artwork to writable native FLAC files.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled)
            }
            HStack {
                if player.savingMetadata { ProgressView().controlSize(.small).accessibilityLabel("Saving metadata") }
                Spacer()
                Button(writable ? "Cancel" : "Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(player.savingMetadata)
                if writable {
                    Button("Save") {
                        guard let url else { return }
                        Task {
                            do {
                                try await player.saveMetadata(draft, original: original, url: url)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft == original || player.savingMetadata)
                }
            }
        }
        .padding(22).frame(width: 405)
        .interactiveDismissDisabled(player.savingMetadata)
    }

    private func chooseArtwork() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 12 * 1024 * 1024 else { throw FLACMetadata.Failure.tooLarge }
            let data = try Data(contentsOf: url)
            try FLACMetadata.validateImage(data)
            draft.artwork = data
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
