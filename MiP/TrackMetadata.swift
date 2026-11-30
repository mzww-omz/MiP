import AVFoundation
import Foundation

struct TrackMetadata: Sendable, Equatable {
    enum Field: String, CaseIterable, Identifiable, Sendable {
        case title = "Title", artist = "Artist", album = "Album", albumArtist = "Album Artist"
        case track = "Track Number", disc = "Disc Number", genre = "Genre", year = "Year"
        var id: Self { self }

        var identifiers: [AVMetadataIdentifier] {
            switch self {
            case .title: [.commonIdentifierTitle, .iTunesMetadataSongName, .id3MetadataTitleDescription]
            case .artist: [.commonIdentifierArtist, .iTunesMetadataArtist, .id3MetadataLeadPerformer]
            case .album: [.commonIdentifierAlbumName, .iTunesMetadataAlbum, .id3MetadataAlbumTitle]
            case .albumArtist: [.iTunesMetadataAlbumArtist, .id3MetadataBand]
            case .track: [.iTunesMetadataTrackNumber, .id3MetadataTrackNumber]
            case .disc: [.iTunesMetadataDiscNumber, .id3MetadataPartOfASet]
            case .genre: [.commonIdentifierType, .iTunesMetadataUserGenre, .id3MetadataContentType]
            case .year: [.iTunesMetadataReleaseDate, .id3MetadataRecordingTime, .id3MetadataYear, .commonIdentifierCreationDate]
            }
        }
    }

    var values: [Field: String] = [:]
    var artwork: Data?
    subscript(_ field: Field) -> String {
        get { values[field] ?? "" }
        set { values[field] = newValue }
    }

    static func read(_ url: URL, includeArtwork: Bool = true) async -> Self {
        if url.pathExtension.lowercased() == "flac", let tags = try? FLACMetadata.read(url, includeArtwork: includeArtwork) { return tags }
        let asset = AVURLAsset(url: url)
        let items = (try? await asset.load(.metadata)) ?? []
        var result = Self()
        for field in Field.allCases {
            for identifier in field.identifiers {
                for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                    if field == .track || field == .disc, identifier.rawValue.hasPrefix("itsk/"),
                       let data = try? await item.load(.dataValue), let number = pair(data) {
                        result[field] = number
                    } else if let value = try? await item.load(.stringValue), !value.isEmpty {
                        result[field] = value
                    }
                    if !result[field].isEmpty { break }
                }
                if !result[field].isEmpty { break }
            }
        }
        guard includeArtwork else { return result }
        for identifier in [AVMetadataIdentifier.commonIdentifierArtwork, .iTunesMetadataCoverArt, .id3MetadataAttachedPicture] {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let data = try? await item.load(.dataValue), !data.isEmpty {
                    result.artwork = data
                    return result
                }
            }
        }
        return result
    }

    static func pair(_ data: Data) -> String? {
        let bytes = Array(data.prefix(6))
        guard bytes.count == 6 else { return nil }
        let number = Int(bytes[2]) * 256 + Int(bytes[3])
        let total = Int(bytes[4]) * 256 + Int(bytes[5])
        guard number > 0 else { return nil }
        return total > 0 ? "\(number)/\(total)" : String(number)
    }
}
