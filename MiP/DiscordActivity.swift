import Foundation

struct DiscordActivity: Codable, Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let paused: Bool
    let startedAt: Date
    let duration: Double
    let pausedPosition: Double

    var payload: [String: Any] {
        let credits = [Self.display(artist), Self.display(album)].filter { !$0.isEmpty }.joined(separator: " · ")
        var state = credits
        if paused {
            let seconds = pausedPosition.isFinite ? Int64(min(max(0, pausedPosition), 86_400_000)) : 0
            let time = "\(seconds / 60):" + String(format: "%02d", Int(seconds % 60))
            state = credits.isEmpty ? "Paused at \(time)" : "Paused at \(time) · \(credits)"
        }
        let details = Self.display(title)
        var activity: [String: Any] = ["type": 2, "details": details.isEmpty ? "Local track" : details]
        if !state.isEmpty { activity["state"] = Self.limit(state) }
        if !paused {
            let start = startedAt.timeIntervalSince1970
            if start.isFinite, start >= 0, start < 1e12 {
                var timestamps = ["start": Int64(start)]
                if duration.isFinite, duration > 0, duration < 1e12 {
                    let end = Int64(start + duration)
                    if end > Int64(start) { timestamps["end"] = end }
                }
                activity["timestamps"] = timestamps
            }
        }
        return activity
    }

    private static func display(_ value: String) -> String {
        let text = String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        guard !text.hasPrefix("/"), !text.hasPrefix("~/"), !text.hasPrefix("./"), !text.hasPrefix("../"),
              !lower.contains("file:"), !text.contains("\\") else { return "" }
        return limit(text)
    }

    private static func limit(_ text: String) -> String {
        var value = ""
        var length = 0
        for character in text {
            length += String(character).utf8.count
            if length > 128 { break }
            value.append(character)
        }
        return value
    }
}
