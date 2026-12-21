import SwiftUI

/// What the man-of-the-match card stands on and how it carries itself once it
/// has turned over. The walkout and the launch announcement both draw from
/// here, so the card looks the same in the two places it is revealed.
/// It is never shown from behind: the light gathers first, and the face
/// arrives into it.
///
/// Nothing lights the card from outside: no lamps, no beams, no sheen passing
/// over it. The only light on the page is what leaves the card's own edges.
enum MatchAwardStage {
    /// The walkout's ground: neutral, and a clear step above the app's darkest
    /// surface. Light and shadow both need something to fall on, and on a
    /// near-black page the card's shadow was lost and its glow had no edge.
    static let ground = Color(white: 0.11)
    /// The card's own pale green, the colour of its rating number. The map's
    /// marker borrows it: a first hint of the card before it arrives.
    static let paleGreen = Color(hex: 0xCEF3DA)
}

// MARK: - Before the card

/// What stands where the card will be before it arrives: no card at all, only
/// its light gathering in the dark. Warm white at the centre, the card's own
/// green further out, so the face lands into a glow that was already its own.
struct AwardCardGatheringLight: View {
    /// 0…1, how close the card is.
    let charge: Double
    /// The card's width, which the light is sized to.
    let width: CGFloat

    var body: some View {
        RadialGradient(colors: [Color(red: 1, green: 0.96, blue: 0.89).opacity(0.30),
                                MatchAwardCardView.green.opacity(0.22),
                                .clear],
                       center: .center, startRadius: 0, endRadius: width * 0.8)
            .frame(width: width * 1.8, height: width * 1.8)
            .scaleEffect(0.55 + 0.45 * charge)
            .opacity(charge)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// How the card face arrives, in one number: out of a blur, tipped back a
/// little and lifted, onto its place. No turn and no back to turn from.
struct AwardCardArrival: ViewModifier {
    /// 0…1, already eased.
    let progress: Double

    func body(content: Content) -> some View {
        content
            .blur(radius: (1 - progress) * 18)
            .rotation3DEffect(.degrees((1 - progress) * 16), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .scaleEffect(0.86 + 0.14 * progress)
            .offset(y: (1 - progress) * 30)
            .opacity(min(1, progress * 1.6))
    }
}

// MARK: - Light and shadow

/// The card's shadow on the ground, as a shape of its own. A `.shadow` on the
/// card would be cut from its content again every frame, and from its glow
/// too, which would darken the very light around it.
struct AwardCardShadow: View {
    let corner: CGFloat
    var strength = 0.30
    var radius: CGFloat = 36
    /// How far below the card it falls.
    var drop: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(.black.opacity(strength))
            .blur(radius: radius)
            .offset(y: drop)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Halation, as on a film photograph: light that leaves the bright edges of
/// the card and blooms into the dark around it. A warm-white core hugging the
/// outline, and a faint green fringe where it dies away.
///
/// Built from the card's outline only, never from its content: masking or
/// blurring the card itself drew a second full card (portrait, blurs and all)
/// every frame, for as long as the card stays up. The shapes never change;
/// only their opacity does, so the breath costs nothing to lay out.
struct AwardCardHalation: View {
    /// The things worth tuning by eye.
    struct Look {
        /// Scales every blur: how far the light travels from the edge.
        var radius: CGFloat = 1
        /// Scales every layer: how much light there is.
        var opacity = 1.0
        /// The light right at the card, a white with a little warmth in it.
        var coreTint = Color(red: 1, green: 0.96, blue: 0.89)
        /// What it decays into further out: the card's own green.
        var fringeTint = MatchAwardCardView.green
        /// Each layer's own strength, from the outline outward. The fringe is
        /// kept slight: any stronger and it is a green wash again, which on a
        /// grey page turns olive.
        var rim = 0.16
        var bloom = 0.14
        var fringe = 0.20
        /// The breath: this share of the light, either way.
        var breathDepth = 0.06
        /// Seconds for one breath.
        var breathPeriod = 6.5
    }

    let corner: CGFloat
    /// 0 is dark and 1 the landed card. The walkout gathers it behind the
    /// back and lets it swell past 1 for the instant of the turn.
    var level = 1.0
    /// Seconds since the card landed. Nil holds the light still, which is
    /// what Reduce Motion asks for.
    var breathing: Double?
    var look = Look()

    /// 1 while the light is held still, a few percent either way while it
    /// breathes.
    private var breath: Double {
        guard let breathing else { return 1 }
        let phase = breathing / look.breathPeriod * 2 * Double.pi
        return 1 + look.breathDepth * sin(phase)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let amount = max(0, level) * breath * look.opacity
        // Where the light leans. Never even all round: it pools off one
        // corner and the one across from it, and the lean turns slowly with
        // the breath, so the glow moves without anyone seeing it move.
        let turn = (breathing ?? 0) / (look.breathPeriod * 3) * 2 * Double.pi
        let lean = CGPoint(x: cos(turn + 2.4), y: sin(turn + 2.4))
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack {
                // The far light: very wide, very faint, the card's green.
                shape.fill(look.fringeTint)
                    .blur(radius: 90 * look.radius)
                    .scaleEffect(1.18)
                    .offset(x: lean.x * w * 0.10, y: lean.y * h * 0.08)
                    .opacity(min(1, look.fringe * amount))
                    .blendMode(.plusLighter)
                // The warm light off the opposite corner, weaker still.
                shape.fill(look.coreTint)
                    .blur(radius: 60 * look.radius)
                    .scaleEffect(1.06)
                    .offset(x: -lean.x * w * 0.08, y: -lean.y * h * 0.07)
                    .opacity(min(1, look.bloom * amount))
                    .blendMode(.plusLighter)
                // What is left of the edge itself: a soft breath of light
                // hugging the outline, no line in it.
                shape.fill(look.coreTint)
                    .blur(radius: 18 * look.radius)
                    .opacity(min(1, look.rim * amount))
                    .blendMode(.plusLighter)
            }
            .frame(width: w, height: h)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
