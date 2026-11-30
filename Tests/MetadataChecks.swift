import AVFoundation
import Foundation

@main struct MetadataChecks {
    static func main() async throws {
        precondition(TrackMetadata.pair(Data([0, 0, 0, 2, 0, 13])) == "2/13")
        precondition(TrackMetadata.pair(Data([0, 0, 0, 0, 0, 13])) == nil)
        precondition(TrackMetadata.pair(Data([0, 0, 0])) == nil)

        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let image = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        let original = try FLACMetadata.read(fixture)
        precondition(original[.title] == "Before")
        var edited = original
        edited[.title] = "After 日本語"
        edited[.albumArtist] = "Album Artist"
        edited[.track] = "2/13"
        edited[.disc] = "1/2"
        edited[.year] = "2026"
        edited.artwork = image
        try FLACMetadata.save(edited, original: original, to: fixture)
        let saved = try FLACMetadata.read(fixture)
        precondition(saved == edited)
        var removed = saved
        removed.artwork = nil
        try FLACMetadata.save(removed, original: saved, to: fixture)
        let afterRemoval = try FLACMetadata.read(fixture)
        precondition(afterRemoval == removed)
        print("Metadata parsing, Unicode, and artwork round trip passed")
    }
}
