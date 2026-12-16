import SwiftUI

/// What the man-of-the-match card stands on and how it carries itself once it
/// has turned over. The walkout and the launch announcement both draw from
/// here, so the card looks the same in the two places it is revealed.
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

// MARK: - The back

/// The back of the card: dark glass, a thin rim that catches the light, and
/// the trophy, glowing harder as the turn gets closer. Drawn to the card's own
/// scale and outline, so nothing jumps when the face takes over at 90°.
struct AwardCardBack: View {
    /// 0…1, how close the turn is.
    let charge: Double

    /// The width its measurements were drawn at.
    private static let designWidth: CGFloat = 300

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / Self.designWidth
            let shape = RoundedRectangle(cornerRadius: proxy.size.width * MatchAwardCardView.cornerRatio,
                                         style: .continuous)
            ZStack {
                shape.fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)],
                                          startPoint: .top, endPoint: .bottom))
                shape.fill(RadialGradient(colors: [MatchAwardCardView.green.opacity(0.10 + 0.5 * charge), .clear],
                                          center: .center, startRadius: 0, endRadius: 160 * unit))
                MatchAwardArrow()
                    .fill(.white.opacity(0.05 + 0.1 * charge))
                    .frame(width: 120 * unit, height: 120 * unit)
                    .offset(y: -10 * unit)
                Image(systemName: "trophy.fill")
                    .font(.system(size: 34 * unit, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35 + 0.65 * charge))
                    .shadow(color: MatchAwardCardView.green.opacity(charge), radius: 18 * unit)
                    .offset(y: 30 * unit)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5 + 0.5 * charge), .white.opacity(0.06)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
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
        var rim = 0.75
        var bloom = 0.42
        var fringe = 0.14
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
        ZStack {
            // The fringe: wide and faint, the last of the light.
            shape.fill(look.fringeTint)
                .blur(radius: 44 * look.radius)
                .scaleEffect(1.03)
                .opacity(min(1, look.fringe * amount))
                .blendMode(.plusLighter)
            // The bloom: the body of the glow. Halation follows brightness,
            // and the card is white at its foot and green at its head.
            shape.fill(LinearGradient(colors: [look.coreTint.opacity(0.45), look.coreTint],
                                      startPoint: .top, endPoint: .bottom))
                .blur(radius: 16 * look.radius)
                .opacity(min(1, look.bloom * amount))
                .blendMode(.plusLighter)
            // The rim: a thin hot line on the outline itself.
            shape.stroke(look.coreTint, lineWidth: 3)
                .blur(radius: 4 * look.radius)
                .opacity(min(1, look.rim * amount))
                .blendMode(.plusLighter)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The pose

/// How the landed card carries itself: it settles into a three-quarter pose,
/// its screen-left edge falling away, then sways around that pose so slowly it
/// reads as weight rather than as motion.
///
/// One rotation about one axis. Two sines on two axes and a bob, which is what
/// this replaces, read as jitter. Apply it outside the card's flip: inside,
/// the face is seen through a half turn and every sign is mirrored.
struct AwardCardDrift: ViewModifier {
    struct Pose {
        /// Degrees about the vertical axis at rest. Negative turns the
        /// screen-left edge away from the viewer; positive, the right one.
        var yaw = -9.0
        /// Degrees about the horizontal axis at rest. Positive tips the top
        /// edge away. None by default: the pose is a turn, not a lean.
        var pitch = 0.0
        /// Degrees of sway either side of `yaw`.
        var sway = 2.5
        /// Seconds for one full sway.
        var period = 7.0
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
        // The sway starts from zero as the pose does, so nothing jumps.
        let phase = max(0, time) / pose.period * 2 * Double.pi
        let yaw = settled * (pose.yaw + pose.sway * sin(phase))
        let pitch = settled * pose.pitch
        // Small turns add like vectors, so the two make one rotation with
        // one perspective instead of two stacked effects with one each.
        let angle = hypot(yaw, pitch)
        let axis: (x: CGFloat, y: CGFloat, z: CGFloat) = angle > 0
            ? (x: CGFloat(pitch / angle), y: CGFloat(yaw / angle), z: 0)
            : (x: 0, y: 1, z: 0)
        content.rotation3DEffect(.degrees(angle), axis: axis, perspective: pose.perspective)
    }
}
