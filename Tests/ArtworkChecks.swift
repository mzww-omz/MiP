import CoreGraphics
import Foundation

@main struct ArtworkChecks {
    static func main() throws {
        let track = URL(fileURLWithPath: "/test-track.flac")
        let fixtures = try CommandLine.arguments.dropFirst().map { path in
            try Data(contentsOf: URL(fileURLWithPath: path))
        }
        let blue = Artwork.load(fixtures[0], url: track)!
        let blueTint = blue.tint!
        precondition(blueTint.blue > blueTint.red && blueTint.blue > blueTint.green)
        precondition(blueTint.blue - min(blueTint.red, blueTint.green) <= 0.31)
        precondition(Artwork.load(fixtures[0], url: track)?.image === blue.image)
        let blueWash = blue.ambientImage!
        precondition(Artwork.load(fixtures[0], url: track)?.ambientImage === blueWash)
        let corner = pixel(blueWash, x: 0, y: 0)
        let center = pixel(blueWash, x: blueWash.width / 2, y: blueWash.height / 2)
        precondition(corner == center && corner[2] > corner[0] && corner[3] == 255,
                     "Blurring a solid cover should preserve its color and opacity at the edges")

        let red = Artwork.load(fixtures[1], url: track)!.tint!
        precondition(red.red > red.green && red.red > red.blue)
        precondition(Artwork.load(fixtures[2], url: track)!.tint == nil)
        let splitCover = Artwork.load(fixtures[3], url: track)!
        let complementary = splitCover.tint ?? .neutral
        let channels = [complementary.red, complementary.green, complementary.blue]
        precondition(channels.max()! - channels.min()! > 0.20, "Complementary hues should produce a visible tint")
        let wash = splitCover.ambientImage!
        let midX = wash.width / 2
        let midY = wash.height / 2
        let left = pixel(wash, x: 0, y: midY)
        let right = pixel(wash, x: wash.width - 1, y: midY)
        let beforeBoundary = pixel(wash, x: midX - 1, y: midY)
        let afterBoundary = pixel(wash, x: midX, y: midY)
        precondition(wash.width < splitCover.image.width && left[0] > right[0])
        precondition(abs(Int(beforeBoundary[0]) - Int(afterBoundary[0])) < 12,
                     "The artwork wash should retain spatial color while smoothing hard boundaries")
        precondition(Artwork.load(Data([0, 1, 2]), url: track) == nil)
        print("Artwork tint, cache reuse, neutral fallback, and ambient blur passed")
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        let sample = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                    CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 4))
    }
}
