import Foundation

private final class DiscordPresenceSession: NSObject, DiscordPresenceIPC {
    private let worker: DiscordPresenceConnection

    init(connection: NSXPCConnection) {
        let worker = DiscordPresenceConnection(pid: connection.processIdentifier)
        self.worker = worker
        super.init()
        connection.invalidationHandler = {
            worker.queue.async { worker.closeSession() }
        }
    }

    func update(_ snapshot: Data?, closing: Bool, reply: @escaping @Sendable (String) -> Void) {
        worker.queue.async { [worker] in
            if closing {
                worker.closeSession()
                reply("Ready when playback starts")
                return
            }
            let activity = snapshot.flatMap { try? JSONDecoder().decode(DiscordActivity.self, from: $0) }
            reply(worker.update(activity))
        }
    }
}

private final class DiscordIPCListener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: DiscordPresenceIPC.self)
        connection.exportedObject = DiscordPresenceSession(connection: connection)
        connection.resume()
        return true
    }
}

// Mutable state and the Discord socket are confined to this serial queue.
private final class DiscordPresenceConnection: @unchecked Sendable {
    let queue = DispatchQueue(label: "MiP.DiscordPresence", qos: .utility)
    private let pid: Int32

    init(pid: Int32) { self.pid = pid }

    private var closed = false
    private var socket: DiscordSocket?
    private var sent: DiscordActivity?
    private var nextConnect = ContinuousClock.now
    private var nextUpdate = ContinuousClock.now
    private var retryStatus = "Waiting for Discord"

    func update(_ activity: DiscordActivity?) -> String {
        guard !closed else { return "Ready when playback starts" }
        guard let activity else {
            clear()
            return "Ready when playback starts"
        }
        do {
            if socket == nil {
                guard .now >= nextConnect else { return retryStatus }
                let connected = try DiscordSocket.connect()
                try connected.handshake()
                socket = connected
            }
            guard let socket else { return retryStatus }
            try socket.checkConnection()
            if sent != activity && .now >= nextUpdate {
                try socket.setActivity(activity, pid: pid)
                sent = activity
                nextUpdate = .now + .seconds(1)
            }
            return "Activity accepted by Discord"
        } catch {
            socket = nil
            sent = nil
            nextUpdate = .now
            nextConnect = .now + .seconds(5)
            switch error {
            case DiscordRPC.Failure.rejected: retryStatus = "Discord rejected the activity. Retrying…"
            default: retryStatus = "Waiting for Discord"
            }
            return retryStatus
        }
    }

    func closeSession() {
        closed = true
        clear()
        socket?.finish()
        socket = nil
    }

    private func clear() {
        // Keep the idle connection so stop and restart do not require another handshake.
        if sent != nil {
            do { try socket?.setActivity(nil, pid: pid) }
            catch { socket = nil }
        }
        sent = nil
        nextConnect = .now
        nextUpdate = .now
    }
}

let listener = NSXPCListener.service()
private let delegate = DiscordIPCListener()
listener.delegate = delegate
listener.resume()
RunLoop.current.run()
