import Foundation
import Observation

@MainActor @Observable final class DiscordPresenceService {
    private static let preference = "discordEnabled"
    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var lastSnapshot: DiscordActivity?
    @ObservationIgnored private var nextCheck = ContinuousClock.now
    @ObservationIgnored private var terminating = false

    var enabled = UserDefaults.standard.bool(forKey: preference) {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.preference) }
    }

    private var connectionStatus = "Ready when playback starts"
    var status: String { enabled ? connectionStatus : "Off" }

    func update(_ activity: DiscordActivity?) async {
        guard !terminating else { return }
        guard enabled, let activity else {
            let wasPublishing = lastSnapshot != nil
            lastSnapshot = nil
            if wasPublishing, let connection, await send(nil, through: connection) == nil {
                connection.invalidate()
                self.connection = nil
            }
            if !terminating { connectionStatus = "Ready when playback starts" }
            return
        }
        guard lastSnapshot != activity || .now >= nextCheck else { return }
        lastSnapshot = activity
        let connection = self.connection ?? connect()
        let reply = await send(try? JSONEncoder().encode(activity), through: connection)
        guard !terminating, self.connection === connection else { return }
        if let reply {
            connectionStatus = reply
            nextCheck = .now + .seconds(1)
        } else {
            connectionStatus = "Waiting for Discord"
            connection.invalidate()
            self.connection = nil
            nextCheck = .now + .seconds(5)
        }
    }

    func shutdown() async {
        terminating = true
        if let connection {
            _ = await send(nil, through: connection, closing: true)
            connection.invalidate()
            self.connection = nil
        }
    }

    private func connect() -> NSXPCConnection {
        let connection = NSXPCConnection(serviceName: "local.mip.player.discord-ipc")
        connection.remoteObjectInterface = NSXPCInterface(with: DiscordPresenceIPC.self)
        connection.resume()
        self.connection = connection
        return connection
    }

    private func send(_ snapshot: Data?, through connection: NSXPCConnection, closing: Bool = false) async -> String? {
        await withCheckedContinuation { continuation in
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                continuation.resume(returning: nil)
            }
            guard let proxy = proxy as? DiscordPresenceIPC else {
                continuation.resume(returning: nil)
                return
            }
            proxy.update(snapshot, closing: closing) { continuation.resume(returning: $0) }
        }
    }
}
