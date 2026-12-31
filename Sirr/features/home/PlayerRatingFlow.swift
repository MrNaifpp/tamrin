import SwiftUI

/// The colour this flow moves forward on, shared by its progress track and its
/// primary button so they read as one motion.
let playerRatingActionTint = Color(red: 0.20, green: 0.47, blue: 0.96)

/// One session shared by the card and the bottom sheet. The published
/// summary stays untouched until the server accepts the submission.
@MainActor @Observable
final class PlayerRatingDraft: Identifiable {
    let position: PlayerPosition
    let hasCard: Bool
    /// False where the card above the sheet stays whole instead of coming in
    /// close on the attribute being set: a sheet too wide for the close-up
    /// (iPhone Duo open). The player sheet draws the card, so it keeps this
    /// current.
    var cardComesClose = true
    var scores: PlayerRatingScores
    var stepIndex: Int {
        didSet { furthestStep = max(furthestStep, stepIndex) }
    }
    private var furthestStep: Int
    var isSubmitting = false
    /// What the group had given this player when the flow opened, for the
    /// outlier check at submit. Nil when it never loaded: the check is skipped.
    let crowd: PlayerRatingSummary?
    /// The outlier question is asked once per draft. Asking on every attempt
    /// would let a rater nudge his numbers until it stops, and so find the
    /// average the lock is hiding.
    var warnedOutlier = false

    init(position: PlayerPosition, initial: PlayerRatingScores?, hasCard: Bool,
         crowd: PlayerRatingSummary? = nil) {
        self.position = position
        self.hasCard = hasCard
        self.crowd = crowd
        scores = initial ?? .neutral
        // With a card, editing starts on the first field with the rater's
        // previous values in place. Keep the summary shortcut without a card.
        let count = position.sport.attributes.count
        stepIndex = initial != nil && !hasCard ? count : 0
        furthestStep = initial == nil ? 0 : count
    }

    var attributes: [PlayerAttribute] { position.sport.attributes }
    var attribute: PlayerAttribute? {
        attributes.indices.contains(stepIndex) ? attributes[stepIndex] : nil
    }
    var overall: Int { scores.overall(for: position) }
    var visibleAttributes: Set<PlayerAttribute> { Set(attributes.prefix(furthestStep + 1)) }
}

struct PlayerRatingSheet: View {
    let playerName: String
    let draft: PlayerRatingDraft
    let submit: @MainActor (PlayerRatingScores) async throws -> SubmitRatingResult
    let onFinish: (PlayerRatingSummary) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var hostWindow: HostWindowMetrics?
    /// The sheet's bottom edge in window coordinates, and the safe area the
    /// sheet itself reports there.
    @State private var sheetEdge = SheetEdge()
    /// The last step has only a line and the submit button left in it, so
    /// the sheet lowers to fit them and gives the finished card the room.
    @State private var detent: PresentationDetent = .medium
    static let resultHeight: CGFloat = 250
    private static let resultDetent = PresentationDetent.height(resultHeight)

    private struct SheetEdge: nonisolated Equatable, Sendable {
        var bottom: CGFloat = 0
        var safeBottom: CGFloat = 0
    }

    /// A sheet resting on the bottom of a wide window (iPhone Duo open, held
    /// sideways) reports no bottom safe area, so its button sat under the
    /// home indicator. When it touches that edge, it keeps clear of it.
    private var homeIndicatorClearance: CGFloat {
        guard let hostWindow, sheetEdge.bottom >= hostWindow.size.height - 1 else { return 0 }
        return max(0, hostWindow.safeArea.bottom - sheetEdge.safeBottom)
    }

    var body: some View {
        NavigationStack {
            PlayerRatingFlowView(
                playerName: playerName,
                draft: draft,
                submit: { try await submit($0) },
                onFinish: onFinish
            )
            // The clearance costs height the half sheet does not have to
            // spare: the step tightens rather than the sheet growing over
            // the card above it.
            .environment(\.tightRatingStep, homeIndicatorClearance > 0)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 12 + homeIndicatorClearance)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: SheetEdge.self) { proxy in
                SheetEdge(bottom: proxy.frame(in: .global).maxY + proxy.safeAreaInsets.bottom,
                          safeBottom: proxy.safeAreaInsets.bottom)
            } action: { sheetEdge = $0 }
            .background {
                if draft.hasCard {
                    Color.black.opacity(0.06).ignoresSafeArea()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("إلغاء") { dismiss() }
                        .fontWeight(.semibold)
                        .disabled(draft.isSubmitting)
                }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .onHostWindowChange { hostWindow = $0 }
        .presentationDetents([.medium, Self.resultDetent], selection: $detent)
        .onChange(of: draft.attribute == nil, initial: true) { _, isResult in
            withAnimation(.smooth(duration: 0.35)) {
                detent = isResult ? Self.resultDetent : .medium
            }
        }
        .presentationDragIndicator(.visible)
        // Keep the card bright. The parent blocks its own actions while editing.
        .presentationBackgroundInteraction(draft.hasCard ? .enabled : .automatic)
        .interactiveDismissDisabled(draft.isSubmitting)
    }
}

struct PlayerRatingFlowView: View {
    let playerName: String
    let draft: PlayerRatingDraft
    let submit: @MainActor (PlayerRatingScores) async throws -> SubmitRatingResult
    let onFinish: (PlayerRatingSummary) -> Void

    @State private var errorMessage: String?
    /// Which side of the group my Overall fell on, kept after the alert has
    /// gone so its title does not blank while it fades.
    @State private var outlier: RatingOutlier?
    @State private var asksAboutOutlier = false
    /// The primary button's height, which the back circle matches.
    @State private var primaryHeight: CGFloat = 52
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tightRatingStep) private var tight

    private var position: PlayerPosition { draft.position }
    private var scores: PlayerRatingScores { draft.scores }
    private var attributes: [PlayerAttribute] { draft.attributes }
    private var stepIndex: Int { draft.stepIndex }
    private var isSummary: Bool { draft.attribute == nil }
    private var overall: Int { draft.overall }
    private var isSubmitting: Bool { draft.isSubmitting }

    var body: some View {
        VStack(spacing: 12) {
            header

            // No scroll view anywhere in here: both steps are sized to fit the
            // half sheet, and each takes the room the sheet offers so the
            // primary button stays on its bottom edge.
            if let attribute = draft.attribute {
                attributeStep(attribute)
                    .frame(maxHeight: .infinity)
            } else {
                summaryStep
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(TamrinFont.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            controls
        }
        .disabled(isSubmitting)
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: stepIndex)
        .animation(.smooth(duration: 0.25), value: errorMessage)
        // A warning he can overrule, not a gate: the rating is his to give.
        // `alert`, as everywhere a sheet has to ask: a dialog anchors to the
        // sheet's bounds and drops its cancel.
        .alert(outlier?.title ?? "", isPresented: $asksAboutOutlier) {
            // Going back is the default: it is the answer a tap made without
            // reading should land on.
            Button("أعدّل التقييم", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("قدّمه كما هو") { beginSubmitting() }
        } message: {
            Text(outlier?.message ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(playerName)
                    .font(TamrinFont.font(size: 15, weight: .bold))
                    .lineLimit(1)

                PositionTag(position: position.rawValue)

                Spacer(minLength: 6)

                Text(isSummary
                     ? String(localized: "النتيجة")
                     : String(localized: "\((stepIndex + 1).tamrinNumber) من \(attributes.count.tamrinNumber)"))
                    .font(TamrinFont.font(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            StepTrack(current: stepIndex, total: attributes.count)
        }
    }

    // MARK: - One attribute

    /// Two layouts, by what is above the sheet.
    ///
    /// With the player's card there, the card already names the attribute and
    /// carries its number, so the sheet does not say either twice. It says the
    /// one thing the card cannot, what that number means, as a single word in
    /// its band's colour, over a ruler tall enough to be the sheet's subject.
    ///
    /// Without a card nothing else on screen says what is being rated, so the
    /// name and the number stay and the word sits under the number. The same
    /// goes for Reduce Motion and for a sheet too wide for the close-up: the
    /// card does not come in close then, and its numbers are too small from
    /// that far to be the only copy.
    private func attributeStep(_ attribute: PlayerAttribute) -> some View {
        let band = RatingBand(scores[attribute])
        let cardSpeaks = draft.hasCard && draft.cardComesClose && !reduceMotion
        return VStack(spacing: tight ? 6 : (cardSpeaks ? 10 : 14)) {
            if cardSpeaks {
                let word = RatingBandWord(band: band, tint: RatingBand.color(for: scores[attribute]), font: tight ? TamrinFont.title3 : TamrinFont.title2)
                word
                ruler(for: attribute, scale: tight ? .tallTight : .tall)
                // The word's own height again, unseen: it is the ruler, not
                // the pair, that sits on the centre of the step.
                word.hidden()
            } else {
                attributeName(attribute)
                attributeValue(attribute, band: band)
                ruler(for: attribute, scale: .compact)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        // Tighter than the step once was. Under a card the unseen twin already
        // leaves air below the ruler; without one, the word under the number
        // took a line that has to come back, since nothing in here scrolls.
        .padding(.vertical, tight ? 4 : (cardSpeaks ? 8 : 12))
    }

    private func attributeName(_ attribute: PlayerAttribute) -> some View {
        Label {
            Text(attribute.title)
                .font(TamrinFont.font(size: 16, weight: .medium))
        } icon: {
            Image(systemName: attribute.symbol)
                .font(.system(size: 16, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .foregroundStyle(.secondary)
    }

    private func attributeValue(_ attribute: PlayerAttribute, band: RatingBand) -> some View {
        VStack(spacing: 0) {
            // The digits roll rather than swap: `numericText` is the system's
            // own odometer, so scrubbing the ruler reads as one moving number.
            Text(scores[attribute].tamrinNumber)
                .font(TamrinFont.font(size: tight ? 48 : 64, weight: .bold))
                .monospacedDigit()
                // The number says what it means while it is being set. A rater
                // meeting this scale for the first time has no idea whether 62
                // is generous or harsh; the colour answers before he reads the
                // word under it.
                .foregroundStyle(RatingBand.color(for: scores[attribute]))
                .contentTransition(.numericText(value: Double(scores[attribute])))
                .animation(.smooth(duration: 0.35), value: scores[attribute])

            RatingBandWord(band: band,
                           tint: RatingBand.color(for: scores[attribute]),
                           font: TamrinFont.font(size: tight ? 13 : 15, weight: .bold))
        }
    }

    private func ruler(for attribute: PlayerAttribute, scale: RatingRuler.Scale) -> some View {
        RatingRuler(
            value: Binding(
                get: { scores[attribute] },
                set: { value in
                    guard draft.attribute == attribute else { return }
                    draft.scores[attribute] = value
                }
            ),
            label: attribute.title,
            scale: scale
        )
        // A decelerating ruler must never write into the next criterion.
        .id(attribute)
    }

    // MARK: - Summary

    /// The card above already shows every number in its band colour, so the
    /// last step is only the promise that the rating stays anonymous, sitting
    /// on the submit button it is about.
    private var summaryStep: some View {
        Label(
            "التقييمات مجهولة، واللاعب يشوف متوسط تقييمه فقط.",
            systemImage: "eye.slash.fill"
        )
        .font(TamrinFont.font(size: 12, weight: .regular))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 10) {
            if stepIndex > 0 {
                // A circle exactly as tall as the primary beside it, measured
                // rather than guessed, so the two read as one row.
                Button {
                    Haptics.selection()
                    draft.stepIndex -= 1
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TamrinTheme.ink)
                        .frame(width: primaryHeight, height: primaryHeight)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("رجوع")
            }

            Button {
                advance()
            } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(primaryTitle)
                        .font(TamrinFont.font(size: 16, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            // Blue: the same forward motion the registration flow uses.
            .tamrinPrimaryAction(tint: playerRatingActionTint)
            .disabled(isSubmitting)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { primaryHeight = $0 }
        }
    }

    private var primaryTitle: String {
        if isSummary { return isSubmitting ? String(localized: "يُحفظ…") : String(localized: "قدّم التقييم") }
        if stepIndex == attributes.count - 1 { return String(localized: "شوف النتيجة") }
        return String(localized: "التالي")
    }

    private func advance() {
        guard !isSubmitting else { return }
        if isSummary {
            // Checked here, in the view, and never in the store: the store
            // saves what it is handed, and the rater has the last word.
            if !draft.warnedOutlier,
               let side = RatingOutlier.check(overall: overall, against: draft.crowd) {
                draft.warnedOutlier = true
                outlier = side
                Haptics.impact(.rigid)
                asksAboutOutlier = true
                return
            }
            beginSubmitting()
        } else {
            Haptics.impact(.light)
            draft.stepIndex += 1
        }
    }

    private func beginSubmitting() {
        guard !isSubmitting else { return }
        draft.isSubmitting = true
        Task { await send() }
    }

    @MainActor
    private func send() async {
        errorMessage = nil
        do {
            switch try await submit(scores) {
            case .saved(let summary):
                Haptics.success()
                onFinish(summary)
            case .isSelf:
                errorMessage = String(localized: "ما تقدر تقيّم نفسك.")
            case .notAMember:
                errorMessage = String(localized: "هذا اللاعب ما عاد عضوًا في المجموعة.")
            case .positionRequired:
                errorMessage = String(localized: "لازم يحدد اللاعب مركزه قبل التقييم.")
            case .outOfRange:
                errorMessage = String(localized: "قيم التقييم لازم تكون بين 0 و 100.")
            }
        } catch {
            Haptics.error()
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
        draft.isSubmitting = false
    }
}

// MARK: - Step track

/// Six segments, filled behind you and hollow ahead — the flow's length is
/// visible from its first screen, which is what stops it feeling open-ended.
private struct StepTrack: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index <= current ? playerRatingActionTint : Color.primary.opacity(0.12))
                    .frame(height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("الخطوة \(min(current + 1, total)) من \(total)")
    }
}

// MARK: - Band word

/// The one word that says what the number under the needle means, in the
/// colour of its band. It changes only when the ruler crosses into another
/// band, so the change is worth a fade of its own.
private struct RatingBandWord: View {
    let band: RatingBand
    /// The value's own colour, faded across band edges. Both the leaving and
    /// the arriving word wear it, so the swap never flashes two colours.
    let tint: Color
    let font: Font
    /// The band on screen. It trails `band` by one change so the direction
    /// is known before the swap is drawn, not after.
    @State private var shown: RatingBand?
    @State private var rising = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = shown ?? band
        // Each word is its own view, so the old one blurs out as the new one
        // blurs in, travelling the way the value went: up the scale the words
        // rise, down it they sink. The system's blur-replace on a spring.
        ZStack {
            Text(current.label)
                .font(font)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .id(current)
                .transition(reduceMotion
                            ? AnyTransition.opacity
                            : AnyTransition(BlurReplaceTransition(configuration: rising ? .upUp : .downUp)))
        }
        .onChange(of: band) { old, new in
            rising = new.rank > old.rank
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { shown = new }
        }
        // Another criterion's ruler starts this view afresh on its own value.
        .onAppear { shown = band }
        // The ruler speaks the number and this word together.
        .accessibilityHidden(true)
    }
}

// MARK: - Slider

/// The 0–100 control: a ruler that scrubs under a fixed centre mark, the way
/// a time or weight picker does. Dragging moves the scale, not a knob, so the
/// number under the mark is always the answer.
///
/// The scale grows the way the language reads, like the steps above it: 100
/// is on the left in Arabic and on the right in English. The scroll view
/// itself is pinned left-to-right and the numbers are laid on it in either
/// order, so its offsets mean the same thing in both.
struct RatingRuler: View {
    @Binding var value: Int
    var label: String
    var scale: Scale

    /// How tall the ruler stands. The needle is the last and tallest of the
    /// ticks: the ones beside it climb to its height.
    struct Scale {
        /// The control's height, and the slot every tick stands in.
        var height: CGFloat
        /// A tick far from the needle.
        var shortTick: CGFloat
        /// The needle, and the height the ticks climb toward.
        var needle: CGFloat

        /// Third in line, under a name and a large number.
        static let compact = Scale(height: 58, shortTick: 3, needle: 30)
        /// Alone under the player's card, where the ruler is what the sheet
        /// is about.
        static let tall = Scale(height: 92, shortTick: 6, needle: 66)
        /// The same when the sheet has less height to give (iPhone Duo open,
        /// held sideways).
        static let tallTight = Scale(height: 70, shortTick: 5, needle: 52)
    }

    /// Enough space to feel every stop.
    private static let unit: CGFloat = 11

    @Environment(\.layoutDirection) private var direction
    @State private var position = ScrollPosition()
    /// Only a hand on the ruler may change the number. A layout pass moves the
    /// scale too, and is put back on the number instead.
    @State private var phase: ScrollPhase = .idle
    @State private var wave = RatingRulerWave()
    /// The ticks only need drawing while something is still moving.
    @State private var isLive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Binding<Int>, label: String, scale: Scale = .compact) {
        self._value = value
        self.label = label
        self.scale = scale
    }

    private var band: RatingBand { RatingBand(value) }

    /// Where the scale stands for a number, and the number it stands on. The
    /// ends are padded by half the ruler, so the two are one multiplication
    /// apart whatever the width.
    private func offset(for value: Int) -> CGFloat {
        CGFloat(direction == .rightToLeft ? 100 - value : value) * Self.unit
    }
    private func stop(at offset: CGFloat) -> Int {
        let tick = Self.tick(at: offset)
        return direction == .rightToLeft ? 100 - tick : tick
    }
    /// The nearest of the 101 ticks, counted from the left.
    private static func tick(at offset: CGFloat) -> Int {
        min(max(Int((offset / unit).rounded()), 0), 100)
    }

    /// Everything that can part the scale from its number: its place, and the
    /// two sizes that place is measured in.
    private struct Standing: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var container: CGFloat
    }

    private struct Activity: Equatable { let phase: ScrollPhase; let value: Int }

    /// Lets the scale come to rest only on a whole number.
    private struct WholeStops: ScrollTargetBehavior {
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            target.rect.origin.x = CGFloat(RatingRuler.tick(at: target.rect.origin.x)) * RatingRuler.unit
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RatingRulerTicks(wave: wave, scale: scale, unit: Self.unit, isLive: isLive)
                    .allowsHitTesting(false)

                // Only the hand's part of the ruler: it scrolls, stops on
                // whole numbers and draws nothing. The ticks above are drawn
                // from where it stands.
                ScrollView(.horizontal) {
                    Color.clear
                        .frame(width: Self.unit * 101, height: scale.height)
                        // Part of the content rather than a margin around it: a
                        // margin that grew with the sheet left the scale standing
                        // some fifteen stops short of the number, unseen until a
                        // finger landed and the number jumped there.
                        .padding(.horizontal, max((geo.size.width - Self.unit) / 2, 0))
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(WholeStops())
                .scrollPosition($position)

                // The mark the number is read against, in the colour of the
                // band it is standing in.
                Capsule()
                    .fill(RatingBand.color(for: value))
                    .frame(width: 5, height: scale.needle)
                    .animation(.smooth(duration: 0.3), value: value)
                    .allowsHitTesting(false)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.08),
                        .init(color: .black, location: 0.92),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .onScrollPhaseChange { _, newPhase, context in
                phase = newPhase
                wave.isHeld = newPhase == .tracking || newPhase == .interacting
                if wave.isHeld {
                    wave.isTouched = true
                    wave.carriedUntil = nil
                }
                // Let go between two stops: the rest of the way to the nearer.
                if newPhase == .idle, abs(context.geometry.contentOffset.x - offset(for: value)) > 0.5 {
                    carry(to: value)
                }
            }
            .onScrollGeometryChange(for: Standing.self) { geometry in
                Standing(offset: geometry.contentOffset.x, content: geometry.contentSize.width,
                         container: geometry.containerSize.width)
            } action: { old, standing in
                wave.needle = standing.offset / Self.unit
                // The sheet opening or turning, never the rater, and only a
                // new size says so.
                if phase == .idle, old.content != standing.content || old.container != standing.container {
                    wave.isTouched = false
                    position.scrollTo(x: offset(for: value))
                    return
                }
                // Not touched since it was laid out, or on its way to a number
                // it was sent to: the scale follows the number, not the
                // number the scale.
                guard wave.isTouched, (wave.carriedUntil ?? .distantPast) < .now else { return }
                // From here on it is the rater's hand, whatever the phase says.
                // Phases come late or not at all when he catches the scale
                // bouncing off its end, and a number that waited for them
                // stood at 100 over a scale standing at 0.
                let stop = stop(at: standing.offset)
                if stop != value { value = stop }
            }
            .onChange(of: value) { _, newValue in
                // Changed from outside: VoiceOver's own swipe, a new draft.
                guard phase == .idle, stop(at: wave.needle * Self.unit) != newValue else { return }
                carry(to: newValue)
            }
            .onAppear {
                wave.isStill = reduceMotion
                wave.needle = offset(for: value) / Self.unit
                position.scrollTo(x: offset(for: value))
            }
            .onChange(of: reduceMotion) { wave.isStill = reduceMotion }
            .task(id: Activity(phase: phase, value: value)) {
                isLive = true
                guard phase == .idle else { return }
                try? await Task.sleep(for: .seconds(1.4))
                if !Task.isCancelled { isLive = false }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: scale.height)
        // The system's own tick for every stop, held to the same settings
        // switch as the rest of the app's haptics.
        .sensoryFeedback(.selection, trigger: value) { _, _ in Haptics.isEnabled }
        // Every stop already ticks, so a selection beat here would be lost in
        // them. Crossing into another band lands as a firmer notch instead.
        .onChange(of: band) { Haptics.impact(.rigid, intensity: 0.7) }
        .accessibilityElement()
        .accessibilityLabel(label)
        // With the card hidden from VoiceOver while rating, this is the only
        // place the number and its word are spoken.
        .accessibilityValue(Text(verbatim: "\(value.tamrinNumber), \(band.label)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: update(to: value + 1)
            case .decrement: update(to: value - 1)
            default: break
            }
        }
    }

    /// Moves the scale to a number, and keeps the ticks it passes on the way
    /// from being read as the rater's.
    private func carry(to number: Int) {
        wave.carriedUntil = .now.addingTimeInterval(0.4)
        withAnimation(.snappy(duration: 0.22)) { position.scrollTo(x: offset(for: number)) }
    }

    private func update(to newValue: Int) {
        let clamped = min(max(newValue, 0), 100)
        guard clamped != value else { return }
        value = clamped
    }
}

/// The ticks, drawn together from where the scale stands.
private struct RatingRulerTicks: View {
    let wave: RatingRulerWave
    let scale: RatingRuler.Scale
    let unit: CGFloat
    let isLive: Bool

    var body: some View {
        TimelineView(.animation(paused: !isLive)) { timeline in
            Canvas { context, size in
                wave.advance(to: timeline.date)
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                let reach = Int((size.width / 2 / unit).rounded(.up)) + 1
                let nearest = Int(wave.needle.rounded())
                // Pulled past either end the scale is further out than its
                // ticks go, and there may be none left to draw.
                for tick in max(nearest - reach, 0)..<max(min(nearest + reach, 100) + 1, max(nearest - reach, 0)) {
                    let climb = wave.climb[tick]
                    let height = scale.shortTick + (scale.needle - scale.shortTick) * climb
                    let width = 2.6 + 0.9 * min(climb, 1)
                    let x = middle.x + (CGFloat(tick) - wave.needle) * unit
                    let bar = CGRect(x: x - width / 2, y: middle.y - height / 2, width: width, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: width / 2),
                                 with: .color(.primary.opacity(0.13 + 0.33 * min(climb, 1))))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// How far each tick has climbed toward the needle's height, between frames.
///
/// Each step nearer the needle is taller than the last by the same ratio, so
/// the rise is slow at first and steep at the end and the needle is where it
/// arrives. The ticks do not jump to those heights, each floats there on its
/// own spring: quick to lift as the needle comes and slow to sink behind it,
/// so a moving scale leaves a wake and settles with a small give.
///
/// A class, so a finger on the ruler redraws the ticks alone.
private final class RatingRulerWave {
    /// The scale's place, in ticks from the left.
    var needle: CGFloat = 0
    /// Under a finger the rise spreads to more of the ticks.
    var isHeld = false
    /// Reduce Motion: heights follow the scale and nothing trails.
    var isStill = false
    /// A finger has been on it since it last changed size.
    var isTouched = false
    /// Until when the scale is moving by itself, to a number it was sent to.
    var carriedUntil: Date?

    private(set) var climb = [CGFloat](repeating: 0, count: 101)
    private var speed = [CGFloat](repeating: 0, count: 101)
    private var spread: CGFloat = RatingRulerWave.rest
    private var last: Date?
    /// Where the scale stood in the frame before.
    private var passed: CGFloat = 0

    /// What is left of the height one tick further out.
    private static let rest: CGFloat = 0.62, held: CGFloat = 0.72

    func advance(to date: Date) {
        guard let last, !isStill else {
            spread = Self.rest
            for tick in climb.indices { climb[tick] = height(at: tick, from: needle); speed[tick] = 0 }
            passed = needle
            self.last = date
            return
        }
        // A pause between frames is a pause in the motion, not a leap.
        let dt = CGFloat(min(max(date.timeIntervalSince(last), 0), 1 / 30))
        self.last = date
        guard dt > 0 else { return }
        spread += ((isHeld ? Self.held : Self.rest) - spread) * (1 - exp(-9 * dt))

        // Short steps, and the needle walked through them: a stiff spring
        // blows up on a long frame, and a fling that crosses three ticks in
        // one would lift the one it landed on and leave the others lying.
        let travel = needle - passed
        let steps = min(max(1, Int((dt * 240).rounded(.up)), Int((abs(travel) * 2).rounded(.up))), 32)
        let slice = dt / CGFloat(steps)
        for step in 1...steps {
            let place = passed + travel * CGFloat(step) / CGFloat(steps)
            for tick in climb.indices {
                let goal = height(at: tick, from: place)
                let lifts = goal > climb[tick]
                let pull: CGFloat = lifts ? 2600 : 150, drag: CGFloat = lifts ? 82 : 19
                speed[tick] += ((goal - climb[tick]) * pull - speed[tick] * drag) * slice
                climb[tick] = min(max(climb[tick] + speed[tick] * slice, 0), 1.06)
            }
        }
        passed = needle
    }

    private func height(at tick: Int, from place: CGFloat) -> CGFloat {
        pow(spread, abs(CGFloat(tick) - place))
    }
}

#Preview {
    PlayerRatingFlowView(
        playerName: "أبو صقر",
        draft: PlayerRatingDraft(position: .midfielder, initial: nil, hasCard: false),
        submit: { _ in .isSelf },
        onFinish: { _ in }
    )
    .padding(20)
    .background(TamrinTheme.sheet)
    .environment(\.layoutDirection, .tamrin)
}

extension EnvironmentValues {
    /// The rating step with less room than a half sheet normally gives it.
    @Entry var tightRatingStep = false
}
