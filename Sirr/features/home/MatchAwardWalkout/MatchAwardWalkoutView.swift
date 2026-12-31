import SwiftUI
import UIKit

/// How far the walkout has come. The page around it follows: its title leaves
/// the light's way, and the cheers arrive with the landed card.
enum WalkoutMoment {
    case playing, light, revealed
}

/// The man-of-the-match walkout: the map eases onto the place the winner is
/// from, then his position, then his rating. Then a light comes down out of
/// the phone onto his own card, standing there in the dark (`AwardReveal`).
///
/// Every layer is a pure function of the elapsed time, so replaying and
/// Reduce Motion are just a different starting time. There is no way past it
/// while it runs. It is short, it plays once per exercise, and closing the
/// page before the card lands leaves it unwatched for next time.
struct MatchAwardWalkoutView: View {
    let player: MatchAwardPlayer
    let stats: MatchAwardPlayerStats
    /// The picture on his card, exactly as he placed it.
    let portrait: UIImage?
    var isDemo = false
    /// Starts on the final frame, for a result already watched.
    var startsRevealed = false
    /// A sheet stands over the page. The card holds still under it: nobody is
    /// looking, and the phone has a keyboard to bring up.
    var isCovered = false
    var onMoment: (WalkoutMoment) -> Void = { _ in }

    @Environment(\.displayScale) private var displayScale
    @State private var window: HostWindowMetrics?
    @State private var prepared: Prepared?

    /// What the walkout plays from. Worked out once: finding the region a
    /// place falls in walks every outline, and the card's pictures take a
    /// moment to draw.
    private struct Prepared {
        let place: WalkoutPlace?
        let line: WalkoutTimeline
        var art: AwardRevealArt
    }

    var body: some View {
        ZStack {
            Color.clear.onHostWindowChange { window = $0 }
            if let prepared {
                WalkoutPlayback(player: player, stats: stats, place: prepared.place, line: prepared.line,
                                art: prepared.art, startsRevealed: startsRevealed, isCovered: isCovered,
                                onMoment: onMoment)
            }
        }
        // Again when iPhone Duo folds or turns: the light has to meet the
        // card where it stands now. The walkout goes on from where it was.
        .task(id: geometry) { await prepare() }
    }

    private var geometry: AwardLightGeometry? { window.map { WalkoutLayout.geometry(in: $0) } }

    private func prepare() async {
        guard let geometry else { return }
        let art = await AwardRevealArt.make(geometry, scale: displayScale) { finish, lettering in
            MatchAwardCardFace(player: player, stats: stats, portrait: portrait, isDemo: isDemo,
                               finish: finish, lettering: lettering)
        }
        guard let art, !Task.isCancelled else { return }
        if prepared != nil {
            prepared?.art = art
        } else {
            let place = WalkoutPlace(for: player)
            prepared = Prepared(place: place, line: WalkoutTimeline(
                hasMap: place != nil, hasRating: stats.isKnown,
                hasPosition: !PlayerCardView.positionTitle(player.position).isEmpty), art: art)
        }
    }
}

// MARK: - Playing it

private struct WalkoutPlayback: View {
    let player: MatchAwardPlayer
    let stats: MatchAwardPlayerStats
    let place: WalkoutPlace?
    let line: WalkoutTimeline
    let art: AwardRevealArt
    let startsRevealed: Bool
    let isCovered: Bool
    let onMoment: (WalkoutMoment) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date.distantFuture
    @State private var run = 0
    /// The card is down and the reveal is over. Replay is offered only then.
    @State private var landed = false
    /// What he won and where he is from, under the card.
    @State private var showsCredit = false
    /// When the clock was stopped under a sheet.
    @State private var heldAt: Date?
    @State private var tilt = PhoneTilt()
    /// The sides the screen keeps for itself. On iPhone Duo's cover screen
    /// one of them holds the camera and the vertical bar, so the words keep
    /// clear of it while the artwork still fills the screen.
    @State private var sides = EdgeInsets()
    private var sideClearance: CGFloat { max(sides.leading, sides.trailing) }

    /// Under Reduce Motion a replay would only jump back to the frame already
    /// on screen, so the button is not offered.
    private var showsReplay: Bool { landed && !reduceMotion }

    /// The scene is one still picture: under Reduce Motion always, and once
    /// the card is down whenever there is nobody to see it move.
    private var isHeld: Bool { reduceMotion || (landed && (isCovered || scenePhase != .active)) }
    /// The card is his to turn, once it is down and as long as he can see it.
    private var turnsWithPhone: Bool { landed && !isHeld }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                // Landed, only the light still moves, and that slowly: half
                // the frames show the same movement. The card turns with the
                // phone outside this clock, at its own pace.
                TimelineView(.animation(minimumInterval: landed ? 1 / 30 : 1 / 60, paused: isHeld)) { context in
                    let t = reduceMotion ? line.rest : max(0, (heldAt ?? context.date).timeIntervalSince(start))
                    scene(t: t, size: proxy.size)
                }
                if showsCredit {
                    WalkoutCredit(place: player.placeLabel)
                        .padding(.horizontal, 24 + sideClearance)
                        .frame(width: proxy.size.width)
                        .offset(y: art.geometry.card.maxY + WalkoutLayout.creditGap)
                        .transition(.opacity.combined(with: .offset(y: 10)))
                }
            }
            .ignoresSafeArea()
            // The scene alone is the one element. Around the whole view this
            // swallowed the replay button, and VoiceOver could not reach it.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .accessibilityAddTraits(.isHeader)
        }
        // The sides only. The cheers and the keyboard move the bottom, and
        // redrawing the scene for that is work under someone's typing.
        .onGeometryChange(for: EdgeInsets.self) {
            EdgeInsets(top: 0, leading: $0.safeAreaInsets.leading, bottom: 0, trailing: $0.safeAreaInsets.trailing)
        } action: { sides = $0 }
        .onChange(of: isHeld) { _, held in hold(held) }
        .onChange(of: turnsWithPhone, initial: true) { _, turns in
            if turns { tilt.start() } else { tilt.stop() }
        }
        .onDisappear { tilt.stop() }
        .turnsPhoneInSimulator(tilt)
        .overlay(alignment: .topTrailing) {
            if showsReplay, !hasVerticalBar {
                replayButton
                    .font(TamrinFont.font(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .buttonStyle(.glass)
                    .padding(.trailing, 20)
                    .padding(.top, 8)
                    .environment(\.layoutDirection, .tamrin)
                    .transition(.opacity)
            }
        }
        // On iPhone Duo's cover screen the floating control would sit under
        // the camera, so it moves to the flow's toolbar and the system places
        // it in its vertical bar.
        .toolbar {
            if showsReplay, hasVerticalBar {
                ToolbarItem(placement: .primaryAction) { replayButton }
            }
        }
        .task(id: run) { await play() }
    }

    private var summary: String {
        if let place = player.placeLabel {
            return String(localized: "رجل المباراة: \(player.name)، من \(place)")
        }
        return String(localized: "رجل المباراة: \(player.name)")
    }

    // MARK: Playback

    /// The light picks its breath up where it left it.
    private func hold(_ held: Bool) {
        if held {
            heldAt = .now
        } else if let heldAt {
            start += Date.now.timeIntervalSince(heldAt)
            self.heldAt = nil
        }
    }

    private func play() async {
        if startsRevealed && run == 0 || reduceMotion {
            start = Date.now.addingTimeInterval(-line.rest)
            landed = true
            showsCredit = true
            onMoment(.revealed)
            return
        }
        landed = false
        showsCredit = false
        tilt.face()
        onMoment(.playing)
        #if DEBUG
        // `-walkoutFrom 8` opens that many seconds in. With nothing to skip
        // it, this is how a later stage is reached while it is being tuned.
        let lead = min(max(HomeDebugMemberFixture.walkoutStartOffset, 0), line.settled)
        #else
        let lead = 0.0
        #endif
        start = Date.now.addingTimeInterval(-lead)
        // Haptics follow the picture: a thud per beat, a heartbeat for each
        // step the light climbs, and the moment it reaches him.
        var beats: [(Double, () -> Void)] = []
        if line.hasMap {
            beats.append((line.markRing, { Haptics.impact(.soft, intensity: 0.7) }))
        }
        if line.hasPosition {
            beats.append((line.positionStart + 0.1, { Haptics.impact(.medium, intensity: 0.8) }))
        }
        if line.hasRating {
            beats.append((line.ratingStart + 0.15, { Haptics.impact(.heavy) }))
        }
        for (index, beat) in AwardReveal.beats.enumerated() {
            let k = Double(index + 1) / Double(AwardReveal.beats.count)
            beats.append((line.light + beat, { Haptics.drumRollPulse(intensity: 0.45 + 0.55 * k) }))
        }
        beats.append((line.light + AwardReveal.lit, { Haptics.impact(.heavy) }))
        beats.append((line.light + AwardReveal.landed - 0.35, { Haptics.success() }))
        // A beat the start has already passed is dropped, never fired late:
        // a handful of overdue thuds at once is a buzz, not a rhythm. What
        // the page has to know is not a beat, and is told either way.
        beats = beats.filter { $0.0 >= lead }
        beats.append((line.light - 0.15, { onMoment(.light) }))
        beats.append((line.light + AwardReveal.landed, { withAnimation(.smooth(duration: 0.6)) { showsCredit = true } }))
        for (time, beat) in beats.sorted(by: { $0.0 < $1.0 }) {
            let wait = time - Date.now.timeIntervalSince(start)
            if wait > 0 {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            }
            beat()
        }
        let settle = line.settled - Date.now.timeIntervalSince(start)
        if settle > 0 { try? await Task.sleep(for: .seconds(settle)) }
        guard !Task.isCancelled else { return }
        withAnimation(.smooth) { landed = true }
        onMoment(.revealed)
    }

    private func replay() {
        withAnimation(.smooth) {
            landed = false
            showsCredit = false
        }
        run += 1
    }

    private var replayButton: some View {
        Button("إعادة", systemImage: "arrow.counterclockwise") { replay() }
            .labelStyle(.iconOnly)
            .accessibilityLabel("إعادة العرض")
    }

    // MARK: The scene

    @ViewBuilder
    private func scene(t: Double, size: CGSize) -> some View {
        ZStack {
            if let place, t < line.mapEnd {
                WalkoutMapStage(place: place, t: t, line: line, size: size,
                                sideClearance: sideClearance, leadingInset: sides.leading)
            }
            // Each beat is drawn only while it is on. Once the card has
            // landed, the card is all that is left to draw.
            if line.hasPosition, t >= line.positionStart, t < line.positionEnd {
                word(PlayerCardView.positionTitle(player.position), t: t,
                     range: (line.positionStart, line.positionEnterEnd, line.positionExitStart, line.positionEnd),
                     fontSize: min(120, size.width * 0.3))
            }
            if line.hasRating, t >= line.ratingStart, t < line.ratingEnd {
                rating(t: t, size: size)
            }
            if t >= line.light {
                AwardRevealStage(art: art, time: t - line.light, isStill: reduceMotion, tilt: tilt)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: Position and rating

    private func word(_ text: String, t: Double, range: (Double, Double, Double, Double), fontSize: CGFloat) -> some View {
        let enter = Ease.out(between(t, range.0, range.1))
        let exit = Ease.smooth(between(t, range.2, range.3))
        return Text(text)
            .font(TamrinFont.font(size: fontSize, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.4)
            .padding(.horizontal, 24 + sideClearance)
            .scaleEffect(lerp(0.92, 1, enter) * (1 + 0.05 * exit))
            .blur(radius: lerp(8, 0, enter) + exit * 10)
            .offset(y: lerp(16, 0, enter))
            .opacity(enter * (1 - exit))
            .compositingGroup()
            .allowsHitTesting(false)
    }

    /// Only for a winner his teammates have rated. Without a rating the beat
    /// is left out of the timeline: there is no number to count up to.
    private func rating(t: Double, size: CGSize) -> some View {
        let enter = between(t, line.ratingStart, line.ratingEnterEnd)
        let exit = Ease.smooth(between(t, line.ratingExitStart, line.ratingEnd))
        let scale = enter < 0.78 ? lerp(0.86, 1.03, Ease.out(enter / 0.78)) : lerp(1.03, 1, Ease.smooth((enter - 0.78) / 0.22))
        // The number rolls up into place, the way a pack rolls its rating,
        // straight to his overall with the award in it.
        let overall = stats.overall
        let rolled = lerp(Double(max(40, overall - 25)), Double(overall), Ease.out(min(1, enter * 1.25)))
        let shown = Int(rolled.rounded())
        let fontSize = min(220, size.width * 0.55)
        return Text(shown.tamrinNumber)
            .font(TamrinFont.font(size: fontSize, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .white.opacity(0.25 * Ease.out(enter)), radius: 30)
            .scaleEffect(scale * (1 + 0.05 * exit))
            .blur(radius: exit * 12)
            .opacity(Ease.out(enter) * (1 - exit))
            .allowsHitTesting(false)
    }
}

/// What he won, and where he is from. It stands under the card, out of the
/// light, and outside the scene's clock: words set again every frame are what
/// used to hold the phone up.
private struct WalkoutCredit: View {
    let place: String?

    var body: some View {
        HStack(spacing: 10) {
            Text("رجل المباراة")
                .font(TamrinFont.font(size: 20, weight: .bold))
                .foregroundStyle(.white)
            if let place {
                // Written the way the nominees' places are.
                Label(place, systemImage: "mappin")
                    .labelStyle(.titleAndIcon)
                    .font(TamrinFont.font(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .environment(\.layoutDirection, .tamrin)
    }
}

// MARK: - Timeline

/// When everything happens, in seconds from the start: about fourteen of them
/// with a map. The card's own part is `AwardReveal`, counted from `light`.
struct WalkoutTimeline {
    let hasMap: Bool
    /// False when nobody has rated him, and the rating beat is left out.
    var hasRating = true
    /// False when no position is on file for him, as for a guest. That beat
    /// is left out too: an empty word would hold a bare stage for its length.
    var hasPosition = true

    // The map: the whole country with his place lit on it, held long
    // enough to be found; then the dive, slow at first and quicker all the
    // way in; the name; out.
    let mapIn = 0.4
    let markIn = 0.4
    let mapZoomStart = 1.6
    let mapZoomEnd = 6.4
    let labelIn = 5.8
    let mapOutStart = 7.4
    let mapEnd = 7.9
    /// The ring opens as the camera arrives, and the soft haptic with it.
    var markRing: Double { mapZoomEnd - 0.1 }

    private var base: Double { hasMap ? mapEnd : 0.8 }
    var positionStart: Double { base }
    var positionEnterEnd: Double { base + 0.45 }
    var positionExitStart: Double { base + 1.15 }
    var positionEnd: Double { hasPosition ? base + 1.5 : base }
    var ratingStart: Double { positionEnd }
    var ratingEnterEnd: Double { ratingStart + 0.6 }
    var ratingExitStart: Double { ratingStart + 1.3 }
    var ratingEnd: Double { hasRating ? ratingExitStart + 0.4 : ratingStart }
    /// The light comes on right after the last word.
    var light: Double { ratingEnd + 0.1 }
    /// The reveal is over: the cheers come in and replay is offered.
    var settled: Double { light + AwardReveal.settled }
    /// Everything has stopped arriving, the card's pose and the light
    /// included. The frame a watched result opens on, and the one Reduce
    /// Motion shows.
    var rest: Double { light + AwardReveal.rest }

    // What the map stage reads, each 0…1 and already eased.
    func mapAppear(_ t: Double) -> Double { between(t, mapIn, mapIn + 0.25) }
    /// Eased in only: it gathers speed gently and is quickest at the end.
    func mapZoom(_ t: Double) -> Double { pow(between(t, mapZoomStart, mapZoomEnd), 2.4) }
    func mapDissolve(_ t: Double) -> Double { Ease.smooth(between(t, mapOutStart, mapEnd)) }
    func markAppear(_ t: Double) -> Double { between(t, markIn, markIn + 0.25) }
    /// Linear, because the ring fades on the same count it grows on.
    func markRingProgress(_ t: Double) -> Double { between(t, markRing, markRing + 0.9) }
    func labelAppear(_ t: Double) -> Double { Ease.out(between(t, labelIn, labelIn + 0.5)) }
}

// MARK: - Layout

/// Full-screen geometry: the light needs room to open between the top of the
/// phone and the card, and the bottom is kept clear for what the card is, and
/// for the cheers that arrive once it has landed.
private enum WalkoutLayout {
    /// The clear space between the card and the words under it.
    static let creditGap: CGFloat = 14
    /// What stands under the card, from the bottom of the screen's safe area
    /// up: the last cheer, the field to write one in, then what he won in one
    /// line.
    private static let footer: CGFloat = 190
    /// The phone on its side: the last cheer stands beside the field, and the
    /// light starts just over the card.
    private static let shortFooter: CGFloat = 122, shortTop: CGFloat = 56
    /// The card's width out of the screen's. What is left on each side is the
    /// light's, and the room it needs to turn.
    private static let across: CGFloat = 0.84

    static func geometry(in window: HostWindowMetrics) -> AwardLightGeometry {
        let size = window.size
        let isShort = size.height < 500
        let top = isShort ? window.safeArea.top + shortTop : max(150, window.safeArea.top + 108)
        let bottom = window.safeArea.bottom + (isShort ? shortFooter : footer)
        let height = max(isShort ? 160 : 200, min(size.height - top - bottom, size.width * across / PlayerCardView.aspectRatio))
        let width = height * PlayerCardView.aspectRatio
        // Room to spare goes under the card's middle and over it alike.
        let y = top + max(0, size.height - top - bottom - height) / 2
        return .screen(size, safeTop: window.safeArea.top,
                       card: CGRect(x: (size.width - width) / 2, y: y, width: width, height: height),
                       corner: width * PlayerCardView.cornerRadius / PlayerCardView.designSize.width)
    }
}

// MARK: - Math

private func between(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / max(b - a, 0.0001))) }
private func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

private enum Ease {
    static func out(_ t: Double) -> Double { 1 - pow(1 - min(1, max(0, t)), 4) }
    static func smooth(_ t: Double) -> Double { let x = min(1, max(0, t)); return x * x * (3 - 2 * x) }
    /// Slow to leave, then rushing in, then settling: a camera diving onto a spot.
    static func zoom(_ t: Double) -> Double { smooth(pow(min(1, max(0, t)), 3)) }
}
