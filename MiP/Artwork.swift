import CoreGraphics
import CoreImage
import Foundation
import ImageIO

struct ArtworkTint: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    static let neutral = Self(red: 0, green: 0, blue: 0)
}

struct Artwork: Sendable {
    let image: CGImage
    let tint: ArtworkTint?
    let ambientImage: CGImage?

    private static let ambientContext = CIContext(options: [.cacheIntermediates: false])

    // NSCache serializes lookup and insertion internally.
    private nonisolated(unsafe) static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 8_000_000
        return cache
    }()
    private final class Entry: NSObject {
        let artwork: Artwork
        init(_ artwork: Artwork) { self.artwork = artwork }
    }

    static func load(_ data: Data, url: URL) -> Self? {
        let key = "\(url.path):\(data.hashValue)" as NSString
        if let cached = cache.object(forKey: key) { return cached.artwork }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 320
              ] as CFDictionary) else { return nil }
        let ambientImage = makeAmbientImage(from: image)
        let artwork = Self(image: image, tint: extractTint(from: image), ambientImage: ambientImage)
        let ambientCost = ambientImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(Entry(artwork), forKey: key, cost: image.bytesPerRow * image.height + ambientCost)
        return artwork
    }

    private static func makeAmbientImage(from image: CGImage) -> CGImage? {
        // This canvas tracks the player's aspect ratio. Its blur scales to about 20–24 points in the window.
        let bounds = CGRect(x: 0, y: 0, width: 96, height: 48)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: Int(bounds.width), height: Int(bounds.height),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let scale = max(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        canvas.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        canvas.fill(bounds)
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2,
                                      width: width, height: height))
        guard let sample = canvas.makeImage() else { return nil }
        let wash = CIImage(cgImage: sample)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 5)
            .cropped(to: bounds)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.65])
        return ambientContext.createCGImage(wash, from: bounds)
    }

    private static func extractTint(from image: CGImage) -> ArtworkTint? {
        let size = 16
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: size * 4, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                          CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        let bytes = data.bindMemory(to: UInt8.self, capacity: size * size * 4)
        var average = ColorSample()
        var hues = Array(repeating: ColorSample(), count: 6)
        for index in stride(from: 0, to: size * size * 4, by: 4) {
            let alpha = Double(bytes[index + 3])
            guard alpha > 0 else { continue }
            let r = Double(bytes[index]) / alpha
            let g = Double(bytes[index + 1]) / alpha
            let b = Double(bytes[index + 2]) / alpha
            let chroma = max(r, g, b) - min(r, g, b)
            guard chroma >= 0.02 else { continue }
            let weight = chroma * alpha
            average.add(r, g, b, weight: weight)

            // The ordering of the channels gives six hue groups around the color wheel.
            let group: Int
            if r >= g && r >= b { group = g >= b ? 0 : 5 }
            else if g >= b { group = r >= b ? 1 : 2 }
            else { group = g >= r ? 3 : 4 }
            hues[group].add(r, g, b, weight: weight)
        }
        // Complementary hues can cancel in the average even on a very colorful cover.
        if average.chroma < 0.18, let dominant = hues.max(by: { $0.weight < $1.weight }) {
            return dominant.tint
        }
        return average.tint
    }

    private struct ColorSample {
        var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0

        mutating func add(_ red: Double, _ green: Double, _ blue: Double, weight: Double) {
            self.red += red * weight
            self.green += green * weight
            self.blue += blue * weight
            self.weight += weight
        }

        var chroma: Double {
            guard weight > 0 else { return 0 }
            return (max(red, green, blue) - min(red, green, blue)) / weight
        }

        var tint: ArtworkTint? {
            guard chroma >= 0.02 else { return nil }
            // Express the hue as offsets so each appearance can set its own brightness.
            let midpoint = (max(red, green, blue) + min(red, green, blue)) / 2
            let scale = 0.30 / weight
            return ArtworkTint(red: (red - midpoint) * scale, green: (green - midpoint) * scale,
                               blue: (blue - midpoint) * scale)
        }
    }
}
