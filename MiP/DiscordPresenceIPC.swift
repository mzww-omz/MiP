import Foundation

@objc protocol DiscordPresenceIPC {
    func update(_ snapshot: Data?, closing: Bool, reply: @escaping @Sendable (String) -> Void)
}
