import SwiftUI

/// The man-of-the-match walkout: the map eases onto the place the winner is
/// from, then his position, then his rating. A dark card back rises while the
/// light behind it gathers, and turns over into his card.
///
/// Nothing lights the scene from outside. The only light is what leaves the
/// card's own edges (`AwardCardHalation`), so there is no lamp, beam or flash
/// to look at: only him.
///
/// Every layer is a pure function of the elapsed time, so replaying and
/// Reduce Motion are just a different starting time. There is no way past it
/// while it runs. It is short, it plays once per exercise, and closing the
/// page before the card lands leaves it unwatched for next time.
struct MatchAwardWalkoutView: View {
    let player: MatchAwardPlayer
    let stats: MatchAwardPlayerStats
    let workspaceID: UUID?
    let isDemo: Bool
    /// Starts on the final frame, for a result already watched.
    let startsRevealed: Bool
    let onRevealed: () -> Void
    /// The reveal is starting over. Whatever arrived with the landed card
    /// steps back until it lands again.
    let onReplay: () -> Void
    /// Where the map lands, and the timing that follows from having one.
    /// Worked out once: finding the region a place falls in walks every
    /// outline, and the scene asks sixty times a second.
    private let place: WalkoutPlace?
    private let line: WalkoutTimeline

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @State private var start = Date.distantFuture
    @State private var run = 0
    /// The card is down and the reveal is over. Replay is offered only then.
    @State private var landed = false
    /// The screen's safe area, read outside the full-bleed scene. On iPhone
    /// Duo's cover screen one side holds the camera and the vertical bar, so
    /// the words keep clear of it while the artwork still fills the screen.
    @State private var safeArea = EdgeInsets()
    private var sideClearance: CGFloat { max(safeArea.leading, safeArea.trailing) }

    /// Under Reduce Motion a replay would only jump back to the frame already
    /// on screen, so the button is not offered.
    private var showsReplay: Bool { landed && !reduceMotion }

    init(player: MatchAwardPlayer, stats: MatchAwardPlayerStats, workspaceID: UUID? = nil,
         isDemo: Bool = false, startsRevealed: Bool = false,
         onRevealed: @escaping () -> Void = {}, onReplay: @escaping () -> Void = {}) {
        self.player = player
        self.stats = stats
        self.workspaceID = workspaceID
        self.isDemo = isDemo
        self.startsRevealed = startsRevealed
        self.onRevealed = onRevealed
        self.onReplay = onReplay
        let place = WalkoutPlace(for: player)
        self.place = place
        line = WalkoutTimeline(hasMap: place != nil, hasRating: stats.isKnown,
                               hasPosition: !PlayerCardView.positionTitle(player.position).isEmpty,
                               hasBoost: false)
    }

    var body: some View {
        ZStack {
            GeometryReader { proxy in
                // Under Reduce Motion the scene is one still frame, so its
                // clock is stopped rather than redrawing the same picture.
                TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
                    let t = reduceMotion ? line.rest : max(0, context.date.timeIntervalSince(start))
                    scene(t: t, size: proxy.size)
                }
            }
            .ignoresSafeArea()
            // The scene alone is the one element. Around the whole view this
            // swallowed the replay button, and VoiceOver could not reach it.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .accessibilityAddTraits(.isHeader)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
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

    // MARK: - Playback

    private func play() async {
        if startsRevealed && run == 0 || reduceMotion {
            start = Date.now.addingTimeInterval(-line.rest)
            landed = true
            onRevealed()
            return
        }
        landed = false
        #if DEBUG
        // `-walkoutFrom 8` opens that many seconds in. With nothing to skip
        // it, this is how a later stage is reached while it is being tuned.
        let lead = min(max(HomeDebugMemberFixture.walkoutStartOffset, 0), line.settled)
        #else
        let lead = 0.0
        #endif
        start = Date.now.addingTimeInterval(-lead)
        // Haptics follow the picture: a thud per beat, a heartbeat under the
        // rising card, and the turn itself.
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
        if line.hasBoost {
            beats.append((line.boostStart + 0.05, { Haptics.impact(.rigid, intensity: 0.7) }))
        }
        var beat = line.lightIn + 0.3
        var gap = 0.5
        while beat < line.cardStart - 0.1 {
            let k = (beat - line.lightIn) / (line.cardStart - line.lightIn)
            beats.append((beat, { Haptics.drumRollPulse(intensity: 0.5 + 0.5 * k) }))
            beat += gap
            gap = max(0.12, gap * 0.78)
        }
        beats.append((line.cardStart, { Haptics.impact(.heavy) }))
        beats.append((line.cardStart + 0.3, { Haptics.success() }))
        // A beat the start has already passed is dropped, never fired late:
        // a handful of overdue thuds at once is a buzz, not a rhythm.
        for (time, beat) in beats.sorted(by: { $0.0 < $1.0 }) where time >= lead {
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
        onRevealed()
    }

    private func replay() {
        withAnimation(.smooth) { landed = false }
        onReplay()
        run += 1
    }

    private var replayButton: some View {
        Button("إعادة", systemImage: "arrow.counterclockwise") { replay() }
            .labelStyle(.iconOnly)
            .accessibilityLabel("إعادة العرض")
    }

    // MARK: - The scene

    @ViewBuilder
    private func scene(t: Double, size: CGSize) -> some View {
        let layout = WalkoutLayout(size: size)
        ZStack {
            if let place, t < line.mapEnd {
                WalkoutMapStage(place: place, t: t, line: line, size: size,
                                sideClearance: sideClearance, leadingInset: safeArea.leading)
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
            if t >= line.lightIn { card(t: t, size: size, layout: layout) }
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

    // MARK: The card

    private func card(t: Double, size: CGSize, layout: WalkoutLayout) -> some View {
        // The light gathers while the heartbeat quickens, then the face
        // arrives into it.
        let arrival = Ease.out(between(t, line.cardStart, line.cardStart + WalkoutTimeline.arrival))
        let land = between(t, line.cardStart, line.cardEnd)
        let pop = land < 0.55 ? lerp(1, 1.05, Ease.out(land / 0.55)) : lerp(1.05, 1, Ease.smooth((land - 0.55) / 0.45))
        let titleIn = Ease.out(between(t, line.cardEnd - 0.2, line.settled))
        // Seconds since it landed. The pose and the glow's breath run on it.
        let rested = t - line.cardEnd
        let w = layout.cardWidth, h = layout.cardHeight
        let corner = w * MatchAwardCardView.cornerRatio

        return ZStack {
            VStack(spacing: 6) {
                Text("رجل المباراة")
                    .font(TamrinFont.font(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                if let name = player.placeLabel {
                    Text(name)
                        .font(TamrinFont.font(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .opacity(titleIn)
            .offset(y: lerp(8, 0, titleIn))
            .position(x: size.width / 2, y: layout.titleY)
            .environment(\.layoutDirection, .tamrin)

            AwardCardGatheringLight(charge: line.charge(at: t) * (1 - 0.8 * arrival), width: w)
                .position(x: size.width / 2, y: layout.cardCenterY)

            if t >= line.cardStart {
                MatchAwardPlayerCard(player: player, workspaceID: workspaceID, isDemo: isDemo, style: .award)
                    .frame(width: w, height: h)
                    // Behind the card and inside its pose, so the shadow and
                    // the glow keep to its outline.
                    .background {
                        AwardCardShadow(corner: corner).opacity(arrival)
                        AwardCardHalation(corner: corner, level: line.glow(at: t),
                                          breathing: reduceMotion ? nil : max(0, rested))
                    }
                    .modifier(AwardCardArrival(progress: arrival))
                    .modifier(AwardCardDrift(time: rested, isStill: reduceMotion))
                    .scaleEffect(pop)
                    .position(x: size.width / 2, y: layout.cardCenterY)
            }
        }
        .frame(width: size.width, height: size.height)
        // The pose has a side. Pinned, so it is the screen-left edge that
        // falls away in Arabic and in English alike.
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }
}

// MARK: - Timeline

/// When everything happens, in seconds from the start. About eleven of them
/// with a map: nothing warms up before the card, so the card is never far.
struct WalkoutTimeline {
    let hasMap: Bool
    /// False when nobody has rated him, and the rating beat is left out.
    var hasRating = true
    /// False when no position is on file for him, as for a guest. That beat
    /// is left out too: an empty word would hold a bare stage for its length.
    var hasPosition = true
    /// True when this award lifted a rated card. The rating beat holds a
    /// moment longer while the number climbs from the old overall to the new.
    var hasBoost = false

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
    var ratingExitStart: Double { ratingStart + (hasBoost ? 2.1 : 1.3) }
    var ratingEnd: Double { hasRating ? ratingExitStart + 0.4 : ratingStart }
    /// The award's lift, once the number has rolled to his old overall.
    var boostStart: Double { ratingStart + 0.9 }
    var boostEnd: Double { boostStart + 0.6 }
    /// The light gathers right after the last word, and the card arrives
    /// into it.
    var lightIn: Double { ratingEnd + 0.1 }
    var cardStart: Double { lightIn + 1.3 }
    var cardEnd: Double { cardStart + 0.95 }
    /// The reveal is over: the cheers come in and replay is offered.
    var settled: Double { cardStart + 1.3 }
    var end: Double { settled + 0.2 }
    /// Everything has stopped arriving, the card's pose included. The frame
    /// a watched result opens on, and the one Reduce Motion shows.
    var rest: Double { max(end, cardEnd + AwardCardDrift.Pose().settle) }

    /// How long the card takes to arrive.
    static let arrival = 0.7

    // What the map stage reads, each 0…1 and already eased.
    func mapAppear(_ t: Double) -> Double { between(t, mapIn, mapIn + 0.25) }
    /// Eased in only: it gathers speed gently and is quickest at the end.
    func mapZoom(_ t: Double) -> Double { pow(between(t, mapZoomStart, mapZoomEnd), 2.4) }
    func mapDissolve(_ t: Double) -> Double { Ease.smooth(between(t, mapOutStart, mapEnd)) }
    func markAppear(_ t: Double) -> Double { between(t, markIn, markIn + 0.25) }
    /// Linear, because the ring fades on the same count it grows on.
    func markRingProgress(_ t: Double) -> Double { between(t, markRing, markRing + 0.9) }
    func labelAppear(_ t: Double) -> Double { Ease.out(between(t, labelIn, labelIn + 0.5)) }

    /// 0…1 as the card gets closer: how much light has gathered.
    func charge(at t: Double) -> Double { pow(between(t, lightIn, cardStart), 1.6) }

    /// How much light the card's edges give off (`AwardCardHalation.level`).
    /// It swells past its resting level as the face arrives, which is the
    /// beat a white flash used to mark, and is at rest once it has landed.
    func glow(at t: Double) -> Double {
        let swell = 1.45, swellAt = 0.22
        let since = t - cardStart
        guard since >= 0 else { return 0 }
        if since < swellAt { return lerp(0, swell, Ease.out(since / swellAt)) }
        return lerp(swell, 1, Ease.smooth((since - swellAt) / (cardEnd - cardStart - swellAt)))
    }
}

// MARK: - Layout

/// Full-screen geometry: the card sits in the upper middle and the bottom is
/// kept clear for the cheers that arrive once it has landed.
private struct WalkoutLayout {
    let size: CGSize
    private var top: CGFloat { 150 }
    private var bottomReserve: CGFloat { 190 }
    var cardHeight: CGFloat {
        min(size.height - top - bottomReserve, size.width * 0.78 / MatchAwardCardView.aspectRatio)
    }
    var cardWidth: CGFloat { cardHeight * MatchAwardCardView.aspectRatio }
    var cardCenterY: CGFloat { top + (size.height - top - bottomReserve) / 2 }
    var titleY: CGFloat { cardCenterY - cardHeight / 2 - 34 }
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
