import SwiftUI

@main struct MiPApp: App {
    @State private var player = PlayerState()
    @NSApplicationDelegateAdaptor private var delegate: MiPAppDelegate

    var body: some Scene {
        Window("MiP", id: "player") {
            PlayerView(player: player)
                .task {
                    delegate.presence = player.discord
                    await player.run()
                }
                .task(id: player.transport) { await player.updatePlaybackPosition() }
                .task { await player.monitorDeviceChanges() }
        }
        .defaultSize(width: 340, height: 190)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Music Folder…", action: player.chooseFolder)
                    .keyboardShortcut("o")
                Button("Refresh Library", action: player.refresh)
                    .keyboardShortcut("r")
                    .disabled(player.folderName == nil)
            }
            CommandMenu("Playback") {
                Button(player.transport == .playing ? "Pause" : "Play", action: player.togglePlay)
                Button("Stop", action: player.stop).keyboardShortcut(".", modifiers: .command)
                Divider()
                Button("Previous Track", action: player.previous)
                Button("Next Track", action: player.next).disabled(!player.canAdvance)
                Toggle("Shuffle", isOn: Binding(get: { player.shuffle }, set: { player.shuffle = $0 }))
                Toggle("Repeat All", isOn: Binding(get: { player.repeatAll }, set: { player.repeatAll = $0 }))
            }
        }
        Settings {
            SettingsView(player: player)
        }
    }
}

@MainActor final class MiPAppDelegate: NSObject, NSApplicationDelegate {
    weak var presence: DiscordPresenceService?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard presence != nil else { return .terminateNow }
        Task {
            await presence?.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
