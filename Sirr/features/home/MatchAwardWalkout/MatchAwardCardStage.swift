import SwiftUI
import UIKit

/// The colours the man-of-the-match card is finished in. The map's marker and
/// the light that shows the card borrow them.
enum MatchAwardStage {
    static let green = Color(hex: 0x18B44C)
    /// The colour of its rating number.
    static let paleGreen = Color(hex: 0xCEF3DA)
}

// MARK: - When

/// The reveal of the winner's card, in seconds from the moment its light
/// comes on.
///
/// The light comes out of the phone and falls. His card is already standing
/// there, unlit, and is first seen by what it stops: a dark card with light
/// getting round its edges, and him a dark shape in front of it. The light
/// climbs with each heartbeat. The card's arrow answers it, two lines rising
/// behind him until they meet over his head, and at that moment the light
/// comes down over the card: his face, then his name and his numbers.
nonisolated enum AwardReveal {
    /// The heartbeats the light climbs on, each closer than the last. The
    /// hand feels the same ones.
    static let beats: [Double] = [0.30, 0.74, 1.09, 1.37, 1.59, 1.76]
    static let arrowRises = 0.90
    /// The arrow's two lines meet, and the light starts down over the card.
    static let lit = 1.95
    static let litThrough = 2.80
    static let letters = 2.45
    static let lettersIn = 2.95
    /// The card has come all the way forward.
    static let landed = 3.05
    /// Nothing is arriving any more: the cheers come in and replay is offered.
    static let settled = 3.45
    /// The frame a result already watched opens on.
    static let rest = 5.2

    /// What the light sinks to once he has been seen.
    private static let calm = 0.44

    /// How much light there is, 0…1 and a breath over.
    static func light(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        var level = 0.18 * out(t / 0.6)
        for beat in beats where t > beat {
            let since = t - beat
            level += 0.82 / Double(beats.count) * out(since / 0.34)
            level += 0.07 * exp(-since / 0.16) * (1 - exp(-since / 0.03))
        }
        let since = t - lit
        if since > 0 {
            level += 0.08 * exp(-since / 0.3) * (1 - exp(-since / 0.05))
            level *= 1 + (calm - 1) * smooth(since / 2.1)
        }
        // At rest it breathes, a few percent either way.
        let resting = t - landed
        if resting > 0 { level *= 1 + 0.07 * sin(resting / 6.5 * 2 * .pi) * smooth(resting / 2) }
        return level
    }

    /// How far the page behind goes down for the light. It never goes out:
    /// the place he was in stays there, frosted, and most of it comes back.
    static func dim(_ t: Double) -> Double {
        0.62 * smooth(t / 0.7) - 0.36 * smooth((t - lit) / 2.1)
    }

    /// The light that gets round the card. Tight and bright while the card is
    /// dark; what is left of it later is the halo's to carry.
    static func rim(_ t: Double) -> Double { light(t) * (1 - 0.45 * smooth((t - lit) / 1.8)) }
    static func halo(_ t: Double) -> Double { smooth((t - lit) / 1.6) }

    /// The light standing in front of the card drains off it as he comes out.
    static func haze(_ t: Double) -> Double { light(t) * (1 - 0.62 * smooth((t - 0.75) / 1.05)) }

    /// The thin line of it along the top of him.
    static func edge(_ t: Double) -> Double { light(t) * smooth((t - 0.25) / 0.9) }

    static func arrow(_ t: Double) -> Double {
        let k = clamp((t - arrowRises) / (lit - arrowRises))
        return k * k * (2.2 - 1.2 * k)
    }

    /// How far down the card the light has come, from just above it to just
    /// past it.
    static func front(_ t: Double) -> Double {
        let k = clamp((t - lit) / (litThrough - lit))
        return -0.05 + 1.45 * (k * k * (3 - 2 * k) * 0.6 + k * 0.4)
    }

    /// The face is a little too bright as the light reaches it.
    static func glare(_ t: Double) -> Double { t < lit ? 0 : 0.42 * exp(-(t - lit) / 0.42) }

    static func lettering(_ t: Double) -> Double { smooth((t - letters) / (lettersIn - letters)) }

    /// It waits a step back, leans in while the light climbs, and comes
    /// forward as it is lit, just past its place and onto it.
    static func scale(_ t: Double) -> Double {
        let waiting = 0.82 + 0.05 * smooth(t / lit)
        let k = clamp((t - lit) / (landed - lit)), back = 1.35
        let x = k - 1
        return waiting + (1 - waiting) * (1 + (back + 1) * x * x * x + back * x * x)
    }

    /// Tipped back until it is lit, like something standing in the dark.
    static func tilt(_ t: Double) -> Double { 7 * (1 - out((t - lit) / (landed - lit))) }

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func smooth(_ x: Double) -> Double { let k = clamp(x); return k * k * (3 - 2 * k) }
    static func out(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
}

// MARK: - What it is made of

/// Everything the reveal moves, drawn once before it starts.
///
/// The scene is asked for a frame sixty times a second, and it goes on for as
/// long as the page is open because the card keeps its sway. It used to hold
/// the live card, so every frame set his name and his numbers again and
/// blurred the card's panel, its glow and its shadow again; the phone was
/// still doing it under the keyboard when someone tried to write to him.
/// These are pictures: a frame only places them.
struct AwardRevealArt {
    let geometry: AwardLightGeometry
    let light: AwardLight.Pictures
    /// The finished card, and the same card before its writing.
    let card: Image
    let bareCard: Image
    /// Him and the panel in front of him, as they are before the light.
    let unlit: Image

    /// Clear room around each picture of the card. A layer turned in space
    /// has a jagged edge where its picture is cut; this keeps the card's own
    /// edge inside the picture.
    static let margin: CGFloat = 2

    /// `face` is his card in a finish, with as much of its writing as asked.
    static func make(_ geometry: AwardLightGeometry, scale: CGFloat,
                     face: (PlayerCardView.Finish, Double) -> some View) async -> AwardRevealArt? {
        async let light = Task.detached(priority: .userInitiated) { AwardLight.pictures(for: geometry) }.value
        func picture(_ content: some View) -> Image? {
            let renderer = ImageRenderer(content: content
                .frame(width: geometry.card.width, height: geometry.card.height)
                // The card's own shadow would fill its corners. The light has
                // a shadow of its own for it.
                .clipShape(.rect(cornerRadius: geometry.corner, style: .continuous))
                .padding(margin))
            renderer.scale = scale
            return renderer.uiImage.map(Image.init(uiImage:))
        }
        guard let card = picture(face(.award, 1)) else { return nil }
        await Task.yield()
        guard let bare = picture(face(.award, 0)) else { return nil }
        await Task.yield()
        guard let unlit = picture(face(.unlit, 0)) else { return nil }
        return await AwardRevealArt(geometry: geometry, light: light, card: card, bareCard: bare, unlit: unlit)
    }
}

// MARK: - The scene

/// The light and his card at one moment. A function of `time` and nothing
/// else, so a replay and a still frame are only a different time.
struct AwardRevealStage: View {
    let art: AwardRevealArt
    /// Seconds since the light came on.
    let time: Double
    /// Reduce Motion: the card stands flat and the light holds still.
    var isStill = false
    /// Whether the page behind goes down for it. A picture inside a page has
    /// no page of its own to dim.
    var dimsPage = true

    var body: some View {
        let geometry = art.geometry
        let scale = AwardReveal.scale(time)
        let level = AwardReveal.light(time)
        ZStack(alignment: .topLeading) {
            if dimsPage { Color.black.opacity(AwardReveal.dim(time)) }
            AwardLightLayer(picture: art.light.air, amount: level)
            AwardLightLayer(picture: art.light.beam, amount: level)
                // It opens to the card's width, whatever that is by now.
                .scaleEffect(x: scale, anchor: .top)

            ZStack(alignment: .topLeading) {
                AwardLightLayer(picture: art.light.shadow, amount: AwardReveal.halo(time))
                AwardLightLayer(picture: art.light.halo, amount: AwardReveal.halo(time) * level / 0.44)
                AwardLightLayer(picture: art.light.rim, amount: AwardReveal.rim(time))
                AwardRevealCard(art: art, time: time)
            }
            .frame(width: geometry.card.width, height: geometry.card.height, alignment: .topLeading)
            .opacity(AwardReveal.smooth(time / 0.5))
            .rotation3DEffect(.degrees(isStill ? 0 : AwardReveal.tilt(time)), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .modifier(AwardCardDrift(time: time - AwardReveal.landed, isStill: isStill))
            .scaleEffect(scale)
            .position(x: geometry.card.midX, y: geometry.card.midY)
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        // The card has a hand and its pose has a side, in Arabic and in
        // English alike.
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AwardLightLayer: View {
    let picture: AwardLight.Picture
    let amount: Double

    var body: some View {
        Image(decorative: picture.image, scale: 1)
            .resizable()
            .frame(width: picture.frame.width, height: picture.frame.height)
            .opacity(min(1, max(0, amount)))
            .offset(x: picture.frame.minX, y: picture.frame.minY)
    }
}

/// His card, from unlit to lit.
private struct AwardRevealCard: View {
    let art: AwardRevealArt
    let time: Double

    /// The dark the card stands in: the award's green with the light gone.
    private static let dark = LinearGradient(
        colors: [Color(red: 0.080, green: 0.155, blue: 0.112), Color(red: 0.050, green: 0.098, blue: 0.070)],
        startPoint: .top, endPoint: .bottom)

    var body: some View {
        let size = art.geometry.card.size
        let shape = RoundedRectangle(cornerRadius: art.geometry.corner, style: .continuous)
        ZStack(alignment: .topLeading) {
            if time < AwardReveal.litThrough {
                shape.fill(Self.dark)
                AwardLightLayer(picture: art.light.haze, amount: AwardReveal.haze(time))
                AwardArrowOfLight(progress: AwardReveal.arrow(time), since: time - AwardReveal.lit, cardWidth: size.width)
                // The light is above and behind him, so it catches his hair,
                // his shoulders and the top of the panel. It is his own
                // outline, a hair higher than he is.
                outline.offset(y: -2.4).opacity(0.22 * AwardReveal.edge(time))
                outline.offset(y: -1.0).opacity(0.62 * AwardReveal.edge(time))
                picture(art.unlit)
                // Some of it is in front of him too, or he would be cut out.
                AwardLightLayer(picture: art.light.haze, amount: 0.30 * AwardReveal.haze(time))
            }
            if time >= AwardReveal.lit { lit(size: size, shape: shape) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder
    private func lit(size: CGSize, shape: RoundedRectangle) -> some View {
        if time < AwardReveal.litThrough {
            let front = AwardReveal.front(time)
            face
                .overlay { shape.fill(Color(red: 0.92, green: 1, blue: 0.95)).opacity(AwardReveal.glare(time)) }
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: front - 0.34), .init(color: .clear, location: front)],
                                   startPoint: .top, endPoint: .bottom)
                        .padding(-AwardRevealArt.margin)
                }
        } else {
            face.overlay { shape.fill(Color(red: 0.92, green: 1, blue: 0.95)).opacity(AwardReveal.glare(time)) }
        }
    }

    private var face: some View {
        let lettering = AwardReveal.lettering(time)
        return ZStack {
            if lettering < 1 { picture(art.bareCard) }
            if lettering > 0 { picture(art.card).opacity(lettering) }
        }
    }

    private var outline: some View {
        picture(art.unlit.renderingMode(.template)).foregroundStyle(Color(red: 0.80, green: 0.97, blue: 0.87))
    }

    private func picture(_ image: Image) -> some View {
        image.resizable().padding(-AwardRevealArt.margin).accessibilityHidden(true)
    }
}

/// The arrow engraved in the award's card, drawn in light before the card is
/// lit: a line up each side, behind him, until the two meet at its tip.
private struct AwardArrowOfLight: View {
    /// 0…1, how much of each line is drawn.
    let progress: Double
    /// Seconds since they met; negative before.
    let since: Double
    let cardWidth: CGFloat

    private static let light = Color(red: 0.86, green: 1, blue: 0.91)
    private static let glow: [(width: CGFloat, amount: Double)] = [
        (20, 0.022), (16, 0.030), (12.5, 0.040), (9.5, 0.055), (7, 0.075), (4.8, 0.11), (3.2, 0.16)]

    /// Brightest where the line is going, and faint where it came from.
    private static func ink(_ amount: Double) -> LinearGradient {
        LinearGradient(colors: [light.opacity(amount), light.opacity(amount * 0.55), light.opacity(amount * 0.10)],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        let unit = cardWidth / PlayerCardView.designSize.width
        let arrow = MatchAwardCardGround.arrow
        // Once met it goes back into the card, where it stays engraved.
        let presence = since < 0 ? min(1, progress * 6) : max(0, 1 - since / 0.45)
        ZStack(alignment: .topLeading) {
            ForEach([false, true], id: \.self) { mirrored in
                let line = MatchAwardArrowSide().trim(to: progress)
                ZStack {
                    // Its glow, in steps too small to see: a blur would be
                    // worked out again for every frame it grows.
                    ForEach(Self.glow, id: \.width) { step in
                        line.stroke(Self.ink(step.amount), style: StrokeStyle(lineWidth: step.width, lineCap: .round, lineJoin: .round))
                    }
                    line.stroke(Self.ink(0.96), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
                .scaleEffect(x: mirrored ? -1 : 1)
            }
            // The two lines meeting.
            RadialGradient(colors: [Self.light.opacity(0.85), Self.light.opacity(0.22), .clear],
                           center: .center, startRadius: 0, endRadius: 46)
                .frame(width: 92, height: 92)
                .position(x: arrow.width * unit / 2, y: 4)
                .opacity(exp(-abs(since) / (since < 0 ? 0.10 : 0.28)))
        }
        .frame(width: arrow.width * unit, height: arrow.height * unit)
        .opacity(presence)
        .offset(x: arrow.minX * unit, y: arrow.minY * unit)
    }
}

// MARK: - The pose

/// How the landed card carries itself: it settles into a lean with its
/// top-left corner falling away, then sways around that lean in a slow circle,
/// so each corner in turn dips away from the viewer: top left, top right,
/// bottom right, bottom left. Small enough that it is felt more than seen.
struct AwardCardDrift: ViewModifier {
    struct Pose {
        /// Degrees about the vertical axis at rest. Negative turns the
        /// screen-left edge away from the viewer.
        var yaw = -7.0
        /// Degrees about the horizontal axis at rest. Positive tips the top
        /// edge away. With `yaw`, the top-left corner leads.
        var pitch = 3.0
        /// Degrees of the circle around the rest pose.
        var sway = 3.2
        /// Seconds for one turn of the circle.
        var period = 9.0
        var perspective: CGFloat = 0.6
        /// Seconds the card takes to ease into the pose once it has landed.
        var settle = 1.4
    }

    /// Seconds since the card landed; negative before it has.
    let time: Double
    /// Reduce Motion keeps the card flat and still.
    var isStill = false
    var pose = Pose()

    func body(content: Content) -> some View {
        let progress: Double = isStill ? 0 : min(1, max(0, time / pose.settle))
        let settled = progress * progress * (3 - 2 * progress)
        // The circle starts from the rest pose as the pose itself does, so
        // nothing jumps. A slower second wave keeps it from reading as a
        // machine going round.
        let phase = max(0, time) / pose.period * 2 * Double.pi
        let wobble = sin(phase * 0.37) * 0.25 + 1
        let yaw = settled * (pose.yaw + pose.sway * wobble * sin(phase))
        let pitch = settled * (pose.pitch + pose.sway * wobble * (cos(phase) - 1))
        // Small turns add like vectors, so the two make one rotation with
        // one perspective instead of two stacked effects with one each.
        let angle = hypot(yaw, pitch)
        let axis: (x: CGFloat, y: CGFloat, z: CGFloat) = angle > 0
            ? (x: CGFloat(pitch / angle), y: CGFloat(yaw / angle), z: 0)
            : (x: 0, y: 1, z: 0)
        content.rotation3DEffect(.degrees(angle), axis: axis, perspective: pose.perspective)
    }
}
