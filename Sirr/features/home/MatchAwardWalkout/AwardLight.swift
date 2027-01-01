import CoreGraphics
import Foundation

/// Where the winner's light comes from and what it falls on, in the scene's
/// own points.
nonisolated struct AwardLightGeometry: Equatable, Sendable {
    /// The scene the light fills.
    var size: CGSize
    /// Where the light leaves the phone, and half its width there.
    var source: CGPoint
    var sourceHalf: CGFloat
    /// The card once it has come all the way forward, and its corner.
    var card: CGRect
    var corner: CGFloat
    /// How far down the light takes to come up from nothing. Zero where it
    /// leaves the phone itself; a picture inside a page has no source to
    /// show, so there it has to start softly.
    var fadeIn: CGFloat = 0
    /// How long the air takes to clear before the scene ends. Zero where the
    /// scene ends with the screen; inside a page, its end showed as a line.
    var fadeOut: CGFloat = 0

    /// The whole screen: the light leaves the camera housing at the top and
    /// the card stands under it.
    ///
    /// iOS doesn't say where the Dynamic Island is, but the safe area does:
    /// it ends 11 points under the island's foot, and only those phones pass
    /// 52. A notch is part of the top edge, and a screen with neither gives
    /// the light from just past that edge.
    static func screen(_ size: CGSize, safeTop: CGFloat, card: CGRect, corner: CGFloat) -> Self {
        let hasIsland = safeTop > 52
        return Self(size: size,
                    source: CGPoint(x: size.width / 2, y: hasIsland ? safeTop - 29.5 : safeTop > 40 ? 6 : -14),
                    sourceHalf: hasIsland ? 48 : 62,
                    card: card, corner: corner)
    }
}

/// The light of the winner's reveal, worked out once and kept as pictures.
///
/// It is one light with one source, so it can only do what light does: open
/// as it falls, stop at the card, and get round it. Everything here follows
/// from two distances, how far a point is from the light's axis and how far
/// from the card's own outline, which is why the light takes the card's shape
/// down to its corners.
///
/// The scene only fades and moves these. Blurring live shapes sixty times a
/// second cost more than the rest of the page together, and it went on under
/// whatever opened over it.
nonisolated enum AwardLight {
    struct Picture: @unchecked Sendable {
        let image: CGImage
        /// Where it goes: in the scene for `air` and `beam`, and measured
        /// from the card's own corner for the rest, which turn with it.
        let frame: CGRect
    }

    struct Pictures: Sendable {
        /// Two quiet tones in the air around the card, one to each side.
        let air: Picture
        /// The light itself, from where it leaves the phone to the card.
        let beam: Picture
        /// What gets round the card: strongest on the edge it strikes, dying
        /// down the sides, and only just meeting underneath.
        let rim: Picture
        /// The wide, faint glow the card rests in once the rim has sunk.
        let halo: Picture
        /// The light standing in front of the card before it is lit, and
        /// creeping in over its edges.
        let haze: Picture
        /// The card's shadow, under it: the light comes from above.
        let shadow: Picture
    }

    // The light is the card's own pale green (`MatchAwardStage.paleGreen`),
    // whiter where it is thickest. The air it passes through takes the
    // award's green, a little warmer on one side than on the other.
    private static let mint = Tone(0.71, 0.92, 0.79)
    private static let pale = Tone(0.90, 0.98, 0.93)
    private static let warm = Tone(0.27, 0.39, 0.20)
    private static let cool = Tone(0.11, 0.38, 0.30)

    static func pictures(for g: AwardLightGeometry) -> Pictures {
        let w = Float(g.size.width), h = Float(g.size.height)
        let sourceX = Float(g.source.x), sourceY = Float(g.source.y), sourceHalf = Float(g.sourceHalf)
        let card = Outline(g)
        let cardWidth = Float(g.card.width), cardHeight = Float(g.card.height)
        let cardTop = Float(g.card.minY), cardX = Float(g.card.midX)
        let fadeIn = Float(g.fadeIn), fadeOut = Float(g.fadeOut)

        // MARK: In the scene

        let airCenter = cardTop + cardHeight * 0.30
        let air = picture(CGRect(origin: .zero, size: g.size), scale: 0.25) { x, y in
            func pool(_ cx: Float) -> Float {
                let dx = (x - cx) / (w * 0.56), dy = (y - airCenter) / (h * 0.40)
                return expf(-(dx * dx + dy * dy) * 1.9)
            }
            let left = pool(cardX - cardWidth * 0.46), right = pool(cardX + cardWidth * 0.46)
            let start = fadeIn > 0 ? smooth(0, fadeIn, y) : 1
            let end = fadeOut > 0 ? 1 - smooth(h - fadeOut, h, y) : 1
            return (warm * (0.36 * left) + cool * (0.38 * right)).scaled(start * end)
        }

        // Past the card's top edge it carries on behind the card for a while,
        // so what shows at the card's shoulders has no end to it.
        let beamHeight = g.card.minY + g.card.height * 0.62
        let endHalf = cardWidth * 0.46
        let beam = picture(CGRect(x: 0, y: 0, width: g.size.width, height: beamHeight), scale: 0.5) { x, y in
            let k = max(0, (y - sourceY) / max(1, cardTop - sourceY))
            let half = sourceHalf + (endHalf - sourceHalf) * powf(k, 1.12)
            let off = abs(x - sourceX)
            // Both ends run out inside the picture: it is drawn narrower
            // while the card stands back, and its edges come into view.
            let across = expf(-1.05 * powf(off / half, 2.3)) * (1 - smooth(w * 0.30, w * 0.47, off))
            let past = expf(-powf(max(0, y - cardTop) / (cardHeight * 0.34), 1.5))
                * (1 - smooth(cardTop + cardHeight * 0.30, cardTop + cardHeight * 0.58, y))
            // It gathers a little on its way down: brightest where it lands.
            let amount = across * past * (0.80 + 0.20 * min(1, k)) * (fadeIn > 0 ? smooth(0, fadeIn, y) : 1)
            return mint.toward(pale, amount).lit(0.92 * amount)
        }

        // MARK: On the card

        let rimMargin: CGFloat = 120
        let rim = picture(CGRect(origin: .zero, size: g.card.size).insetBy(dx: -rimMargin, dy: -rimMargin), scale: 1) { x, y in
            let d = max(0, card.distance(x, y))
            let down = min(1, max(0, y / cardHeight))
            let strength = 0.80 * expf(-powf(down * 1.5, 1.2)) + 0.20
            let reach = 20 + 24 * down
            // Runs out before the picture does.
            let end = 1 - smooth(Float(rimMargin) * 0.55, Float(rimMargin) * 0.98, d)
            let amount = strength * expf(-powf(d / reach, 1.12)) * end
            return mint.toward(pale, amount * 0.6).lit(0.86 * amount)
        }

        let haloMargin: CGFloat = 170
        let halo = picture(CGRect(origin: .zero, size: g.card.size).insetBy(dx: -haloMargin, dy: -haloMargin), scale: 0.5) { x, y in
            let d = max(0, card.distance(x, y))
            let down = min(1, max(0, (y + 60) / (cardHeight + 60)))
            let strength = 1 - 0.62 * down
            let end = 1 - smooth(Float(haloMargin) * 0.45, Float(haloMargin) * 0.98, d)
            let near = 0.20 * expf(-powf(d / 26, 1.2)), far = 0.20 * expf(-powf(d / 74, 1.3))
            return (pale * near + mint * far).scaled(strength * end)
        }

        let haze = picture(CGRect(origin: .zero, size: g.card.size), scale: 1) { x, y in
            let d = card.distance(x, y)
            let down = y / cardHeight
            let fallen = 0.60 * expf(-powf(down * 1.9, 1.35))
            let edge = 0.40 * expf(-max(0, -d) / 9) * (0.85 * expf(-powf(down * 1.5, 1.2)) + 0.15)
            return mint.lit(min(0.9, fallen + edge) * (1 - smooth(-0.7, 0.7, d)))
        }

        let shadowDrop: CGFloat = 26, shadowMargin: CGFloat = 90
        let shadow = picture(CGRect(origin: CGPoint(x: 0, y: shadowDrop), size: g.card.size)
            .insetBy(dx: -shadowMargin, dy: -shadowMargin), scale: 0.5) { x, y in
            let d = card.distance(x, y - Float(shadowDrop))
            return Tone(0, 0, 0).lit(0.34 * (1 - smooth(-46, 74, d)))
        }

        return Pictures(air: air, beam: beam, rim: rim, halo: halo, haze: haze, shadow: shadow)
    }

    // MARK: - The card's outline

    private struct Outline: Sendable {
        let halfWidth, halfHeight, corner: Float
        init(_ g: AwardLightGeometry) {
            halfWidth = Float(g.card.width / 2); halfHeight = Float(g.card.height / 2); corner = Float(g.corner)
        }
        /// How far a point is from the card's edge, measured from the card's
        /// top-left corner. Negative inside.
        func distance(_ x: Float, _ y: Float) -> Float {
            let qx = abs(x - halfWidth) - halfWidth + corner, qy = abs(y - halfHeight) - halfHeight + corner
            let ox = max(qx, 0), oy = max(qy, 0)
            return sqrtf(ox * ox + oy * oy) + min(max(qx, qy), 0) - corner
        }
    }

    // MARK: - Colour

    private struct Tone: Sendable {
        var r, g, b: Float
        init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }
        func toward(_ other: Tone, _ k: Float) -> Tone {
            Tone(r + (other.r - r) * k, g + (other.g - g) * k, b + (other.b - b) * k)
        }
        func lit(_ amount: Float) -> Ink { Ink(r: r * amount, g: g * amount, b: b * amount, a: amount) }
        static func * (tone: Tone, amount: Float) -> Ink { tone.lit(amount) }
    }

    /// Premultiplied, the way a picture stores it.
    private struct Ink: Sendable {
        var r, g, b, a: Float
        func scaled(_ k: Float) -> Ink { Ink(r: r * k, g: g * k, b: b * k, a: a * k) }
        static func + (x: Ink, y: Ink) -> Ink { Ink(r: x.r + y.r, g: x.g + y.g, b: x.b + y.b, a: x.a + y.a) }
    }

    private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: - Drawing

    /// Works out one picture over `frame`, `scale` pixels to the point. The
    /// light is soft everywhere, so it needs far fewer pixels than the screen
    /// has.
    private static func picture(_ frame: CGRect, scale: CGFloat,
                                _ ink: @escaping @Sendable (Float, Float) -> Ink) -> Picture {
        let columns = max(1, Int((frame.width * scale).rounded())), rows = max(1, Int((frame.height * scale).rounded()))
        let stepX = Float(frame.width) / Float(columns), stepY = Float(frame.height) / Float(rows)
        let left = Float(frame.minX), top = Float(frame.minY)
        let pixels = PixelStore(count: columns * rows * 4)
        DispatchQueue.concurrentPerform(iterations: rows) { row in
            var noise = UInt32(truncatingIfNeeded: row &* 7_919 &+ 17)
            var out = pixels.base + row * columns * 4
            let y = top + (Float(row) + 0.5) * stepY
            for column in 0..<columns {
                let value = ink(left + (Float(column) + 0.5) * stepX, y)
                // Rounded up or down at random, never to the nearest: a glow
                // this faint has fewer steps than pixels, and they would show
                // as rings.
                noise = noise &* 1_664_525 &+ 1_013_904_223
                let dither = Float(noise >> 8) / Float(1 << 24)
                let alpha = min(255, max(0, value.a * 255 + dither))
                out[0] = UInt8(min(alpha, max(0, value.r * 255 + dither)))
                out[1] = UInt8(min(alpha, max(0, value.g * 255 + dither)))
                out[2] = UInt8(min(alpha, max(0, value.b * 255 + dither)))
                out[3] = UInt8(alpha)
                out += 4
            }
        }
        let data = Data(bytes: pixels.base, count: pixels.count)
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: columns * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { preconditionFailure("A bitmap of \(columns)×\(rows) could not be made") }
        return Picture(image: image, frame: frame)
    }

    /// The rows are written side by side by several threads, each to its own.
    private final class PixelStore: @unchecked Sendable {
        let base: UnsafeMutablePointer<UInt8>
        let count: Int
        init(count: Int) {
            self.count = count
            base = .allocate(capacity: count)
            base.initialize(repeating: 0, count: count)
        }
        deinit { base.deallocate() }
    }
}
