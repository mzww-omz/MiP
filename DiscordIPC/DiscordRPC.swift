import Darwin
import Foundation

enum DiscordRPC {
    static let applicationID = "1576522009335308378"
    private static let maxBodySize = 1_048_576

    enum Opcode: UInt32 {
        case handshake, frame, close, ping, pong
    }

    enum Failure: Error {
        case unavailable, disconnected, timeout, malformed, rejected
    }

    struct Frame {
        let opcode: Opcode
        let body: Data
        let consumed: Int

        func object() throws -> [String: Any] {
            guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw Failure.malformed
            }
            return object
        }
    }

    static func encode(_ opcode: Opcode, body: Data) -> Data {
        let header = [opcode.rawValue.littleEndian, UInt32(body.count).littleEndian]
        return header.withUnsafeBytes { Data($0) } + body
    }

    static func decode(_ bytes: Data) throws -> Frame? {
        guard bytes.count >= 8 else { return nil }
        let (rawOpcode, length) = bytes.withUnsafeBytes {
            (UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)),
             Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))))
        }
        guard let opcode = Opcode(rawValue: rawOpcode), length <= maxBodySize else { throw Failure.malformed }
        let consumed = 8 + length
        guard bytes.count >= consumed else { return nil }
        return Frame(opcode: opcode, body: Data(bytes.dropFirst(8).prefix(length)), consumed: consumed)
    }

    static func handshake() throws -> Data {
        encode(.handshake, body: try JSONSerialization.data(withJSONObject: ["v": 1, "client_id": applicationID]))
    }

    static func setActivity(_ activity: DiscordActivity?, pid: Int32, nonce: String) throws -> Data {
        let args: [String: Any] = ["pid": pid, "activity": activity?.payload as Any? ?? NSNull()]
        let body = try JSONSerialization.data(withJSONObject: ["cmd": "SET_ACTIVITY", "nonce": nonce, "args": args])
        return encode(.frame, body: body)
    }
}

// All socket operations run on the service's serial background executor.
final class DiscordSocket {
    private let fd: Int32
    private var incoming = Data()

    static func connect() throws -> DiscordSocket {
        let environment = ProcessInfo.processInfo.environment
        var temp = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &temp, temp.count)
        let userTemp = length > 0 && length <= temp.count
            ? String(decoding: temp.prefix(length - 1).map(UInt8.init(bitPattern:)), as: UTF8.self)
            : "/tmp"
        let directories = ["XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP"].compactMap { environment[$0] }
            + [userTemp, "/tmp"]
        let deadline = ContinuousClock.now + .milliseconds(250)
        var visited = Set<String>()
        for directory in directories where directory.hasPrefix("/") && visited.insert(directory).inserted {
            for index in 0..<10 {
                let path = URL(fileURLWithPath: directory).appendingPathComponent("discord-ipc-\(index)").path
                if let socket = open(path, until: deadline) { return socket }
            }
        }
        throw DiscordRPC.Failure.unavailable
    }

    private static func open(_ path: String, until deadline: ContinuousClock.Instant) -> DiscordSocket? {
        var address = sockaddr_un()
        let pathBytes = path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: pathBytes.map(UInt8.init(bitPattern:))) }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let socket = DiscordSocket(fd)
        var enabled: Int32 = 1
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return nil }
        let addressLength = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, addressLength)
            }
        }
        if result == 0 { return socket }
        guard errno == EINPROGRESS,
              (try? socket.wait(for: Int16(POLLOUT), until: deadline)) == true else { return nil }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else { return nil }
        return socket
    }

    private init(_ fd: Int32) { self.fd = fd }
    deinit { Darwin.close(fd) }

    func handshake() throws {
        try exchange(DiscordRPC.handshake()) { object in
            if object["evt"] as? String == "ERROR" { throw DiscordRPC.Failure.rejected }
            return object["cmd"] as? String == "DISPATCH" && object["evt"] as? String == "READY"
        }
    }

    func setActivity(_ activity: DiscordActivity?, pid: Int32) throws {
        let nonce = UUID().uuidString
        try exchange(DiscordRPC.setActivity(activity, pid: pid, nonce: nonce)) { object in
            guard object["nonce"] as? String == nonce else { return false }
            guard object["evt"] as? String != "ERROR" else { throw DiscordRPC.Failure.rejected }
            guard object["cmd"] as? String == "SET_ACTIVITY" else { throw DiscordRPC.Failure.malformed }
            return true
        }
    }

    func finish() {
        let body = Data(#"{"code":1000,"message":"Normal closure"}"#.utf8)
        try? write(DiscordRPC.encode(.close, body: body), until: .now + .milliseconds(100))
    }

    // Drain unsolicited frames and detect a closed connection even when playback is unchanged.
    func checkConnection() throws {
        for _ in 0..<16 {
            let deadline = ContinuousClock.now + .milliseconds(200)
            guard let frame = try readFrame(until: deadline, blocking: false) else { return }
            _ = try response(frame, until: deadline)
        }
    }

    private func exchange(_ command: Data, matches: ([String: Any]) throws -> Bool) throws {
        let deadline = ContinuousClock.now + .seconds(1)
        try write(command, until: deadline)
        while .now < deadline {
            guard let frame = try readFrame(until: deadline) else { break }
            if let object = try response(frame, until: deadline), try matches(object) { return }
        }
        throw DiscordRPC.Failure.timeout
    }

    private func response(_ frame: DiscordRPC.Frame, until deadline: ContinuousClock.Instant) throws -> [String: Any]? {
        switch frame.opcode {
        case .frame: return try frame.object()
        case .ping: try write(DiscordRPC.encode(.pong, body: frame.body), until: deadline)
        case .pong: break
        case .close: throw DiscordRPC.Failure.disconnected
        case .handshake: throw DiscordRPC.Failure.malformed
        }
        return nil
    }

    private func readFrame(until deadline: ContinuousClock.Instant, blocking: Bool = true) throws -> DiscordRPC.Frame? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        repeat {
            if let frame = try DiscordRPC.decode(incoming) {
                incoming.removeFirst(frame.consumed)
                return frame
            }
            guard try wait(for: Int16(POLLIN), until: deadline, blocking: blocking) else { return nil }
            let count = recv(fd, &buffer, buffer.count, 0)
            if count > 0 { incoming.append(contentsOf: buffer.prefix(count)) }
            else if count == 0 || (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) {
                throw DiscordRPC.Failure.disconnected
            }
        } while .now < deadline
        if blocking { throw DiscordRPC.Failure.timeout }
        return nil
    }

    private func write(_ data: Data, until deadline: ContinuousClock.Instant) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                guard try wait(for: Int16(POLLOUT), until: deadline) else { throw DiscordRPC.Failure.timeout }
                let count = send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                if count > 0 { offset += count }
                else if count == 0 || (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) {
                    throw DiscordRPC.Failure.disconnected
                }
            }
        }
    }

    private func wait(for events: Int16, until deadline: ContinuousClock.Instant, blocking: Bool = true) throws -> Bool {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        repeat {
            let remaining = ContinuousClock.now.duration(to: deadline).components
            let milliseconds = remaining.seconds * 1_000 + remaining.attoseconds / 1_000_000_000_000_000
            if blocking && milliseconds < 0 { return false }
            let timeout = blocking ? Int32(clamping: max(1, milliseconds)) : 0
            let result = poll(&descriptor, 1, timeout)
            if result == 0 { return false }
            if result > 0, descriptor.revents & events != 0 { return true }
            if result > 0 || errno != EINTR { throw DiscordRPC.Failure.disconnected }
        } while .now < deadline
        return false
    }
}
