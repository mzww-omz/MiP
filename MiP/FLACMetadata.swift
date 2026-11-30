import Foundation
import ImageIO
import UniformTypeIdentifiers

enum FLACMetadata {
    private static let signature = Data("fLaC".utf8)
    private static let keys: [TrackMetadata.Field: [String]] = [
        .title: ["TITLE"], .artist: ["ARTIST"], .album: ["ALBUM"],
        .albumArtist: ["ALBUMARTIST", "ALBUM ARTIST"], .track: ["TRACKNUMBER"],
        .disc: ["DISCNUMBER"], .genre: ["GENRE"], .year: ["DATE", "YEAR"]
    ]

    private struct Block {
        var kind: UInt8
        var bytes: Data
    }

    static func read(_ url: URL, includeArtwork: Bool = true) throws -> TrackMetadata {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let blocks = try readBlocks(input)
        return try metadata(from: blocks, includeArtwork: includeArtwork)
    }

    private static func metadata(from blocks: [Block], includeArtwork: Bool = true) throws -> TrackMetadata {
        let comments = try comments(in: blocks).fields
        var tags = TrackMetadata()
        for field in TrackMetadata.Field.allCases {
            guard let names = keys[field] else { continue }
            tags[field] = names.lazy.compactMap { name in
                comments.first { key($0) == name }.flatMap { $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) }
            }.first ?? ""
        }
        for (field, names) in [(TrackMetadata.Field.track, ["TRACKTOTAL", "TOTALTRACKS"]),
                               (.disc, ["DISCTOTAL", "TOTALDISCS"])] where !tags[field].isEmpty && !tags[field].contains("/") {
            if let total = comments.first(where: { names.contains(key($0)) })?.split(separator: "=", maxSplits: 1).last,
               let number = Int(total), number > 0 {
                tags[field] += "/\(number)"
            }
        }
        guard includeArtwork else { return tags }
        let pictures = blocks.filter { $0.kind == 6 }
        tags.artwork = (pictures.first(where: isFrontCover) ?? pictures.first).flatMap { try? picture($0.bytes) }
        return tags
    }

    static func save(_ draft: TrackMetadata, original: TrackMetadata, to url: URL) throws {
        let fileManager = FileManager.default
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var writingError: Error?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do {
                let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isWritableKey, .fileSizeKey,
                                                  .contentModificationDateKey, .fileIdentifierKey]
                let before = try target.resourceValues(forKeys: keys)
                guard before.isRegularFile == true, before.isSymbolicLink != true, before.isWritable == true else {
                    throw Failure.readOnly
                }
                let input = try FileHandle(forReadingFrom: target)
                defer { try? input.close() }
                var blocks = try readBlocks(input)
                guard try metadata(from: blocks) == original else { throw Failure.changed }
                let (vendor, existingFields) = try comments(in: blocks)
                var fields = existingFields
                var changedTags = false
                for field in TrackMetadata.Field.allCases where draft[field] != original[field] {
                    guard let names = Self.keys[field], let preferred = names.first else { continue }
                    var aliases = names
                    if field == .track { aliases += ["TRACKTOTAL", "TOTALTRACKS"] }
                    if field == .disc { aliases += ["DISCTOTAL", "TOTALDISCS"] }
                    fields.removeAll { aliases.contains(key($0)) }
                    if !draft[field].isEmpty { fields.append("\(preferred)=\(draft[field])") }
                    changedTags = true
                }
                if changedTags {
                    var data = Data()
                    put(vendor, into: &data, littleEndian: true)
                    put(UInt32(fields.count), into: &data, littleEndian: true)
                    for field in fields { put(Data(field.utf8), into: &data, littleEndian: true) }
                    if let index = blocks.firstIndex(where: { $0.kind == 4 }) {
                        blocks[index].bytes = data
                    } else { blocks.append(Block(kind: 4, bytes: data)) }
                }
                if draft.artwork != original.artwork {
                    // Remove cover images while preserving other picture types if possible.
                    if blocks.contains(where: isFrontCover) { blocks.removeAll(where: isFrontCover) }
                    else if let index = blocks.firstIndex(where: { $0.kind == 6 }) { blocks.remove(at: index) }
                    if let image = draft.artwork {
                        blocks.append(Block(kind: 6, bytes: try makePicture(image)))
                    } else {
                        // The player would fall back to any other picture still present.
                        blocks.removeAll { $0.kind == 6 }
                    }
                }
                guard blocks.allSatisfy({ $0.bytes.count <= 0xFF_FFFF }) else { throw Failure.tooLarge }
                let replacement = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                      appropriateFor: target, create: true)
                defer { try? fileManager.removeItem(at: replacement) }
                let temporary = replacement.appendingPathComponent(target.lastPathComponent)
                try signature.write(to: temporary)
                let output = try FileHandle(forWritingTo: temporary)
                defer { try? output.close() }
                try output.seekToEnd()
                for (index, block) in blocks.enumerated() {
                    let count = block.bytes.count
                    try output.write(contentsOf: Data([
                        block.kind | (index == blocks.count - 1 ? 128 : 0),
                        UInt8(truncatingIfNeeded: count >> 16), UInt8(truncatingIfNeeded: count >> 8),
                        UInt8(truncatingIfNeeded: count)
                    ]))
                    try output.write(contentsOf: block.bytes)
                }
                guard let first = try input.read(upToCount: 1_048_576), !first.isEmpty else { throw Failure.invalid }
                try output.write(contentsOf: first)
                while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try output.write(contentsOf: chunk)
                }
                try output.synchronize()
                try output.close()
                var refreshed = target
                refreshed.removeAllCachedResourceValues()
                let after = try refreshed.resourceValues(forKeys: keys)
                guard before.fileSize == after.fileSize, before.contentModificationDate == after.contentModificationDate,
                      before.fileIdentifier == after.fileIdentifier else { throw Failure.changed }
                _ = try fileManager.replaceItemAt(target, withItemAt: temporary, backupItemName: nil)
            } catch { writingError = error }
        }
        if let error = coordinationError ?? writingError { throw error }
    }

    private static func readBlocks(_ file: FileHandle) throws -> [Block] {
        guard try file.read(upToCount: 4) == signature else { throw Failure.invalid }
        var blocks: [Block] = []
        var size = 0
        while blocks.count < 4096 {
            guard let header = try file.read(upToCount: 4), header.count == 4 else { throw Failure.invalid }
            let count = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            size += count
            guard size <= 64 * 1024 * 1024 else { throw Failure.tooLarge }
            let bytes = count == 0 ? Data() : try file.read(upToCount: count) ?? Data()
            let kind = header[0] & 127
            guard bytes.count == count, kind != 127,
                  blocks.isEmpty ? (kind == 0 && count == 34) : kind != 0 else { throw Failure.invalid }
            blocks.append(Block(kind: kind, bytes: bytes))
            if header[0] & 128 != 0 { return blocks }
        }
        throw Failure.tooLarge
    }

    private static func comments(in blocks: [Block]) throws -> (vendor: Data, fields: [String]) {
        let comments = blocks.filter { $0.kind == 4 }
        guard comments.count <= 1 else { throw Failure.invalid }
        guard let block = comments.first else { return (Data("MiP".utf8), []) }
        var reader = Reader(data: block.bytes, littleEndian: true)
        let vendor = try reader.takeField()
        let count = try reader.takeNumber()
        guard count <= (block.bytes.count - reader.offset) / 4 else { throw Failure.invalid }
        var fields: [String] = []
        for _ in 0..<count {
            guard let field = String(data: try reader.takeField(), encoding: .utf8), field.contains("=") else {
                throw Failure.invalid
            }
            fields.append(field)
        }
        guard reader.offset == block.bytes.count else { throw Failure.invalid }
        return (vendor, fields)
    }

    private static func key(_ field: String) -> String {
        String(field.prefix(while: { $0 != "=" })).uppercased()
    }

    private static func isFrontCover(_ block: Block) -> Bool {
        block.kind == 6 && block.bytes.starts(with: [0, 0, 0, 3])
    }

    private static func picture(_ data: Data) throws -> Data? {
        var reader = Reader(data: data, littleEndian: false)
        _ = try reader.takeNumber()
        let mime = try reader.takeField()
        _ = try reader.takeField()
        _ = try reader.take(16)
        return mime == Data("-->".utf8) ? nil : try reader.takeField()
    }

    static func validateImage(_ data: Data) throws {
        _ = try makePicture(data)
    }

    private static func makePicture(_ data: Data) throws -> Data {
        guard data.count <= 12 * 1024 * 1024 else { throw Failure.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let mime = UTType(identifier as String)?.preferredMIMEType,
              ["image/jpeg", "image/png"].contains(mime),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? UInt32,
              let height = props[kCGImagePropertyPixelHeight] as? UInt32,
              (1...16000).contains(width), (1...16000).contains(height),
              CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32
              ] as CFDictionary) != nil else { throw Failure.image }
        var block = Data()
        put(3, into: &block)
        put(Data(mime.utf8), into: &block)
        put(0, into: &block)
        put(width, into: &block)
        put(height, into: &block)
        put((props[kCGImagePropertyDepth] as? UInt32 ?? 8) * (mime == "image/jpeg" ? 3 : 4), into: &block)
        put(0, into: &block)
        put(data, into: &block)
        return block
    }

    private struct Reader {
        let data: Data
        let littleEndian: Bool
        var offset = 0

        mutating func take(_ count: Int) throws -> Data {
            guard count <= data.count - offset else { throw Failure.invalid }
            defer { offset += count }
            return data.subdata(in: offset..<(offset + count))
        }

        mutating func takeNumber() throws -> Int {
            let bytes = try take(4)
            return (littleEndian ? Array(bytes.reversed()) : Array(bytes)).reduce(0) { ($0 << 8) | Int($1) }
        }

        mutating func takeField() throws -> Data {
            let length = try takeNumber()
            return try take(length)
        }
    }

    private static func put(_ number: UInt32, into data: inout Data, littleEndian: Bool = false) {
        var value = littleEndian ? number.littleEndian : number.bigEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }

    private static func put(_ field: Data, into data: inout Data, littleEndian: Bool = false) {
        put(UInt32(field.count), into: &data, littleEndian: littleEndian)
        data.append(field)
    }

    enum Failure: LocalizedError {
        case invalid, tooLarge, readOnly, changed, image
        var errorDescription: String? {
            switch self {
            case .invalid: "The file does not contain a supported native FLAC header."
            case .tooLarge: "The metadata exceeds the supported size. Choose a JPEG or PNG under 12 MB."
            case .readOnly: "This file is read-only."
            case .changed: "The file changed while the editor was open. Reopen the editor before saving."
            case .image: "Choose a valid JPEG or PNG image up to 16,000 pixels per side."
            }
        }
    }
}
