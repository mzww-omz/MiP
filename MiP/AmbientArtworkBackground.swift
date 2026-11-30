import SwiftUI

struct AmbientArtworkBackground: View {
    let image: CGImage?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let veil = colorScheme == .dark ? Color.black.opacity(0.48) : Color.white.opacity(0.50)
        GeometryReader { geometry in
            if reduceMotion {
                if let image {
                    AmbientWash(image: image, size: geometry.size, veil: veil)
                }
            } else {
                AmbientArtworkCrossfade(image: image, size: geometry.size, veil: veil)
            }
        }
        .compositingGroup()
    }
}

private struct AmbientArtworkCrossfade: View {
    let image: CGImage?
    let size: CGSize
    let veil: Color
    @State private var layers: [CGImage] = []
    @State private var latestImage: CGImage?
    @State private var isFading = false

    var body: some View {
        ZStack {
            ForEach(layers, id: \.self) { layer in
                AmbientWash(image: layer, size: size, veil: veil)
                    .zIndex(layer === layers.last ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: image, initial: true) {
            latestImage = image
            showLatestImage()
        }
    }

    private func showLatestImage() {
        // Finish the current dissolve before fading to the latest request, keeping at most two images.
        guard !isFading, latestImage !== layers.last else { return }
        isFading = true
        withAnimation(.easeInOut(duration: 0.65)) {
            if let latestImage {
                layers.append(latestImage)
            } else {
                layers.removeAll()
            }
        } completion: {
            if layers.count == 2 { layers.removeFirst() }
            isFading = false
            showLatestImage()
        }
    }
}

private struct AmbientWash: View {
    let image: CGImage
    let size: CGSize
    let veil: Color

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
            .overlay(veil)
    }
}
