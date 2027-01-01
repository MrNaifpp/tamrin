import SwiftUI
import CoreImage

/// What lies behind the player on the man-of-the-match card: green falling to
/// white, with the rising arrow engraved in it
/// (Figma cSWIOqMrkJHwZpXXnrnJlM / 948:29684). It is the whole of what the
/// award adds under his picture; the card itself is `PlayerCardView`, in
/// `finish: .award`.
struct MatchAwardCardGround: View {
    /// Where the arrow stands, in the card's own units. The walkout draws it
    /// in light on this same spot before the card is lit, so it has to be read
    /// from here.
    static let arrow = CGRect(x: 49.51, y: 40.37, width: 271.17, height: 270.43)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [MatchAwardStage.green, .white], startPoint: .top, endPoint: .bottom)
            MatchAwardArrow()
                .fill(MatchAwardStage.green.opacity(0.15)
                    .shadow(.inner(color: .black.opacity(0.25), radius: 4.33, y: 2.166)))
                .frame(width: Self.arrow.width, height: Self.arrow.height)
                .offset(x: Self.arrow.minX, y: Self.arrow.minY)
        }
    }

    /// The ground and him in front of it, as the panel's glass shows them:
    /// out of focus, and solid to the card's very edge.
    ///
    /// SwiftUI's blur has nothing past the card to average with. Left alone it
    /// fades out there and the sharp picture comes through. Told to be opaque
    /// it takes in black, and the panel stood dark from side to side where
    /// the design has it pale. Here the card's own edge goes on past it, which
    /// is how the design's background blur works.
    nonisolated static func glass(from ground: CGImage, blur: CGFloat) -> CGImage? {
        let picture = CIImage(cgImage: ground)
        // The card is rarely a whole number of pixels, so its last row and
        // column are partly clear. Those are not the edge that goes on.
        let solid = picture.cropped(to: picture.extent.insetBy(dx: 1, dy: 1))
        // No working space: the design mixes the colours as they are written.
        let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
        return context.createCGImage(solid.clampedToExtent().applyingGaussianBlur(sigma: blur),
                                     from: picture.extent, format: .RGBA8, colorSpace: ground.colorSpace)
    }
}

/// The rising arrow, its path taken from the Figma vector.
struct MatchAwardArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = MatchAwardArrowSide().path(in: rect)
        for point in MatchAwardArrowSide.corners(in: rect).dropLast().reversed() {
            path.addLine(to: CGPoint(x: rect.minX + rect.maxX - point.x, y: point.y))
        }
        path.closeSubpath()
        return path
    }
}

/// Its left side alone, from the foot of the shaft up and out to the tip. Two
/// of these, one of them mirrored, climb and meet there.
struct MatchAwardArrowSide: Shape {
    static func corners(in rect: CGRect) -> [CGPoint] {
        [CGPoint(x: 103.26, y: 355.019), CGPoint(x: 103.26, y: 196.194), CGPoint(x: 0, y: 196.194), CGPoint(x: 178, y: 0)]
            .map { CGPoint(x: rect.minX + $0.x * rect.width / 356, y: rect.minY + $0.y * rect.height / 355.019) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(Self.corners(in: rect))
        return path
    }
}
