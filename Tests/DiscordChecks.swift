import Foundation

@main struct DiscordChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let activity = DiscordActivity(title: "  曲名  ", artist: "Artist", album: "Album",
                                       paused: false, startedAt: now, duration: 180, pausedPosition: 0)
        let command = try DiscordRPC.setActivity(activity, pid: 42, nonce: "abc")
        let frame = try DiscordRPC.decode(command)
        precondition(frame?.opcode == .frame && frame?.consumed == command.count)
        precondition(Array(command.prefix(4)) == [1, 0, 0, 0])
        for length in [0, 7, command.count - 1] {
            let partial = try DiscordRPC.decode(Data(command.prefix(length)))
            precondition(partial == nil)
        }
        let ping = DiscordRPC.encode(.ping, body: Data([0xEF, 0x02]))
        let first = try DiscordRPC.decode(command + ping)!
        let second = try DiscordRPC.decode(Data((command + ping).dropFirst(first.consumed)))
        precondition(second?.opcode == .ping && second?.body == Data([0xEF, 0x02]))
        do {
            _ = try DiscordRPC.decode(Data([1, 0, 0, 0, 1, 0, 16, 0]))
            preconditionFailure("Oversized body accepted")
        } catch DiscordRPC.Failure.malformed {}
        let body = try JSONSerialization.jsonObject(with: frame!.body) as! [String: Any]
        let args = body["args"] as! [String: Any]
        let payload = args["activity"] as! [String: Any]
        precondition(body["cmd"] as? String == "SET_ACTIVITY" && body["nonce"] as? String == "abc")
        precondition(args["pid"] as? Int == 42 && payload["type"] as? Int == 2)
        precondition(payload["details"] as? String == "曲名" && payload["state"] as? String == "Artist · Album")
        precondition(payload["timestamps"] as? [String: Int64] == ["start": 1_795_000_000, "end": 1_795_000_180])
        let paused = DiscordActivity(title: "/Users/example/song.flac", artist: "file:///private/artist",
                                     album: "Album", paused: true, startedAt: now, duration: 180, pausedPosition: 72).payload
        precondition(paused["details"] as? String == "Local track" && paused["state"] as? String == "Paused at 1:12 · Album")
        precondition(paused["timestamps"] == nil)
        let clear = try DiscordRPC.setActivity(nil, pid: 42, nonce: "clear")
        let clearFrame = try DiscordRPC.decode(clear)!
        let clearBody = try JSONSerialization.jsonObject(with: clearFrame.body) as! [String: Any]
        precondition((clearBody["args"] as? [String: Any])?["activity"] is NSNull)
        let handshake = try DiscordRPC.decode(DiscordRPC.handshake())!
        let hello = try JSONSerialization.jsonObject(with: handshake.body) as! [String: Any]
        precondition(handshake.opcode == .handshake && hello["v"] as? Int == 1)
        precondition(hello["client_id"] as? String == "1576522009335308378")
        print("Discord IPC framing, handshake, and activity payloads passed")
    }
}
