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
/// Layout direction is pinned left-to-right so dragging the ruler left brings
/// larger values from the right to the marker, just like the reference.
struct RatingRuler: View {
    @Binding var value: Int
    var label: String
    var scale: Scale

    /// How tall the ruler stands. The numbers belong to one drawing: a tick
    /// is laid out at its full height and squashed toward the short one, and
    /// the needle has to clear the tallest tick.
    struct Scale {
        /// The control's height, and the slot every tick stands in.
        var height: CGFloat
        /// A tick under the needle.
        var tallTick: CGFloat
        /// A tick seven stops away or more.
        var shortTick: CGFloat
        var needle: CGFloat

        /// Third in line, under a name and a large number.
        static let compact = Scale(height: 58, tallTick: 18, shortTick: 3, needle: 28)
        /// Alone under the player's card, where the ruler is what the sheet
        /// is about.
        static let tall = Scale(height: 92, tallTick: 44, shortTick: 7, needle: 64)
        /// The same when the sheet has less height to give (iPhone Duo open,
        /// held sideways).
        static let tallTight = Scale(height: 70, tallTick: 34, shortTick: 6, needle: 50)
    }

    /// The reference leaves enough space to feel every stop, with distant
    /// values collapsing to dots and the values around the marker growing.
    private static let unit: CGFloat = 11

    @State private var centredValue: Int?
    /// Only a hand on the ruler may change the number. While the sheet is
    /// still growing into place the scroll view lays itself out again and
    /// reports whichever tick passes the middle, which used to walk a fresh
    /// 50 to 90 and back to 71 before the rater touched anything.
    @State private var phase: ScrollPhase = .idle

    init(value: Binding<Int>, label: String, scale: Scale = .compact) {
        self._value = value
        self.label = label
        self.scale = scale
        _centredValue = State(initialValue: value.wrappedValue)
    }

    private var band: RatingBand { RatingBand(value) }

    var body: some View {
        GeometryReader { geo in
            let viewportMidX = geo.size.width / 2
            let unit = Self.unit
            let viewportSpace = "rating-ruler-viewport"
            let tallTick = scale.tallTick
            let shortTick = scale.shortTick

            ZStack {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0...100, id: \.self) { tick in
                            Capsule()
                                .fill(Color.primary)
                                .frame(width: 3, height: tallTick)
                                .frame(width: unit, height: scale.height)
                                .visualEffect { content, proxy in
                                    // Measure the rendered tick inside the
                                    // fixed viewport — not inside the moving
                                    // scroll content — so seven neighbours on
                                    // either side grow toward the marker.
                                    let frame = proxy.frame(in: .named(viewportSpace))
                                    let distance = abs(frame.midX - viewportMidX) / unit
                                    let proximity = max(0, 1 - min(distance / 7, 1))
                                    let visibleHeight = shortTick + (tallTick - shortTick) * pow(proximity, 0.82)
                                    return content
                                        .scaleEffect(y: visibleHeight / tallTick)
                                        .opacity(Double(0.12 + proximity * 0.18))
                                }
                                .id(tick)
                                .accessibilityHidden(true)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .contentMargins(
                    .horizontal,
                    max((geo.size.width - unit) / 2, 0),
                    for: .scrollContent
                )
                .scrollTargetBehavior(.viewAligned(anchor: .center))
                .scrollPosition(id: $centredValue, anchor: .center)

                // The mark the number is read against, in the colour of the
                // band it is standing in.
                Capsule()
                    .fill(RatingBand.color(for: value))
                    .frame(width: 5, height: scale.needle)
                    .animation(.smooth(duration: 0.3), value: value)
                    .allowsHitTesting(false)
            }
            .coordinateSpace(name: viewportSpace)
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
            .onScrollPhaseChange { _, newPhase in
                phase = newPhase
                // Settled somewhere the number is not (a layout pass moved it,
                // not the rater): back to the number.
                if newPhase == .idle, centredValue != value { centredValue = value }
            }
            .onChange(of: centredValue) { _, newValue in
                guard let newValue, newValue != value else { return }
                switch phase {
                case .tracking, .interacting, .decelerating:
                    value = newValue
                default:
                    centredValue = value
                }
            }
            .onChange(of: value) { _, newValue in
                guard centredValue != newValue else { return }
                withAnimation(.snappy(duration: 0.22)) { centredValue = newValue }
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

    private func update(to newValue: Int) {
        let clamped = min(max(newValue, 0), 100)
        guard clamped != value else { return }
        value = clamped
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
