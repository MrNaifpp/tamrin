import SwiftUI

/// What a score looks like.
///
/// Hue carries it — red through amber to green — because that reading is
/// already in everyone before they open the app, and it needs no legend beside
/// the number.
///
/// The stops are not evenly spread on purpose. Half the range is spent getting
/// out of red, green proper is not reached until 85, and the deep green belongs
/// to 95 and up: a ramp that turned green at the midpoint would tell a rater he
/// had said something good when he had said something average, which is the
/// exact judgement the colour exists to sharpen.
enum RatingTint {
    /// Score → hue in degrees, interpolated between.
    private static let stops: [(score: Double, hue: Double)] = [
        (0, 0),      // red
        (50, 20),    // burnt orange — the neutral start, still nearer red
        (70, 58),    // yellow-green
        (85, 124),   // green proper
        (95, 140),   // deep green
        (100, 146)
    ]

    static func of(_ score: Int) -> Color {
        let value = Double(min(max(score, 0), 100))
        var hue = stops[stops.count - 1].hue
        for index in 1..<stops.count where value <= stops[index].score {
            let low = stops[index - 1]
            let high = stops[index]
            let span = high.score - low.score
            let progress = span > 0 ? (value - low.score) / span : 0
            hue = low.hue + (high.hue - low.hue) * progress
            break
        }
        // Deepening rather than only turning: the top of the scale reads as a
        // richer, darker green rather than a brighter one, so the nineties do
        // not glare. Full depth by 95, which is where the scale is meant to
        // look like it has been earned.
        let depth = min(max((value - 85) / 10, 0), 1)
        return Color(
            hue: hue / 360,
            saturation: 0.72 + 0.22 * depth,
            brightness: 0.98 - 0.30 * depth
        )
    }
}

/// The colour this flow moves forward on, shared by its progress track and its
/// primary button so they read as one motion.
let playerRatingActionTint = Color(red: 0.20, green: 0.47, blue: 0.96)

/// One session shared by the card and the bottom sheet. The published
/// summary stays untouched until the server accepts the submission.
@MainActor @Observable
final class PlayerRatingDraft: Identifiable {
    let position: PlayerPosition
    let hasCard: Bool
    var scores: PlayerRatingScores
    var stepIndex: Int {
        didSet { furthestStep = max(furthestStep, stepIndex) }
    }
    private var furthestStep: Int
    var isSubmitting = false

    init(position: PlayerPosition, initial: PlayerRatingScores?, hasCard: Bool) {
        self.position = position
        self.hasCard = hasCard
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

    var body: some View {
        NavigationStack {
            PlayerRatingFlowView(
                playerName: playerName,
                draft: draft,
                submit: { try await submit($0) },
                onFinish: onFinish
            )
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        .presentationDetents([.medium])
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    .frame(maxHeight: .infinity, alignment: .top)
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

    /// The same visual hierarchy as the reference picker: a quiet label, one
    /// dominant value, then a ruler moving beneath a fixed centre mark.
    private func attributeStep(_ attribute: PlayerAttribute) -> some View {
        VStack(spacing: 14) {
            Label {
                Text(attribute.title)
                    .font(TamrinFont.font(size: 16, weight: .medium))
            } icon: {
                Image(systemName: attribute.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(.secondary)

            // The digits roll rather than swap: `numericText` is the system's
            // own odometer, so scrubbing the ruler reads as one moving number.
            Text(scores[attribute].tamrinNumber)
                .font(TamrinFont.font(size: 74, weight: .bold))
                .monospacedDigit()
                // The number says what it means while it is being set. A rater
                // meeting this scale for the first time has no idea whether 62
                // is generous or harsh; the colour is the part of the answer
                // that needs no reading.
                .foregroundStyle(RatingTint.of(scores[attribute]))
                .contentTransition(.numericText(value: Double(scores[attribute])))
                .animation(.smooth(duration: 0.35), value: scores[attribute])


            RatingRuler(
                value: Binding(
                    get: { scores[attribute] },
                    set: { value in
                        guard draft.attribute == attribute else { return }
                        draft.scores[attribute] = value
                    }
                ),
                label: attribute.title
            )
            // A decelerating ruler must never write into the next criterion.
            .id(attribute)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
    }

    // MARK: - Summary

    /// Cut to the half sheet it has to fit: the crest sits beside its band
    /// instead of above it, which is the row that bought the six bars their
    /// room back.
    private var summaryStep: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                RatingCrest(value: overall, size: 60)

                VStack(alignment: .leading, spacing: 2) {
                    Text(RatingBand.label(for: overall))
                        .font(TamrinFont.font(size: 17, weight: .bold))

                    // Naming the weighting is what keeps the number from looking
                    // arbitrary: a defender's Overall is not a striker's average.
                    Text("محسوب بأوزان مركز \(position.title)")
                        .font(TamrinFont.font(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            AttributeGrid(scores: scores, sport: position.sport, onSelect: { attribute in
                Haptics.selection()
                draft.stepIndex = attributes.firstIndex(of: attribute) ?? 0
            })

            Label(
                "التقييمات مجهولة، واللاعب يشوف متوسط تقييمه فقط.",
                systemImage: "eye.slash.fill"
            )
            .font(TamrinFont.font(size: 11, weight: .regular))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Controls

    private var controls: some View {
        HStack(spacing: 10) {
            if stepIndex > 0 {
                // A circular icon button, sized by the system rather than by a
                // frame of mine: asking a capsule to hold one glyph is what
                // produced a ball taller than the primary beside it.
                Button {
                    Haptics.selection()
                    draft.stepIndex -= 1
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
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
            draft.isSubmitting = true
            Task { await send() }
        } else {
            Haptics.impact(.light)
            draft.stepIndex += 1
        }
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

    /// The reference leaves enough space to feel every stop, with distant
    /// values collapsing to dots and the values around the marker growing.
    private static let unit: CGFloat = 11
    private static let height: CGFloat = 58

    @State private var centredValue: Int?

    init(value: Binding<Int>, label: String) {
        self._value = value
        self.label = label
        _centredValue = State(initialValue: value.wrappedValue)
    }

    var body: some View {
        GeometryReader { geo in
            let viewportMidX = geo.size.width / 2
            let unit = Self.unit
            let viewportSpace = "rating-ruler-viewport"

            ZStack {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0...100, id: \.self) { tick in
                            Capsule()
                                .fill(Color.primary)
                                .frame(width: 3, height: 18)
                                .frame(width: unit, height: Self.height)
                                .visualEffect { content, proxy in
                                    // Measure the rendered tick inside the
                                    // fixed viewport — not inside the moving
                                    // scroll content — so seven neighbours on
                                    // either side grow toward the marker.
                                    let frame = proxy.frame(in: .named(viewportSpace))
                                    let distance = abs(frame.midX - viewportMidX) / unit
                                    let proximity = max(0, 1 - min(distance / 7, 1))
                                    let visibleHeight = 3 + 15 * pow(proximity, 0.82)
                                    return content
                                        .scaleEffect(y: visibleHeight / 18)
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

                // The mark the number is read against.
                Capsule()
                    .fill(.red)
                    .frame(width: 5, height: 28)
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
            .onChange(of: centredValue) { _, newValue in
                guard let newValue, newValue != value else { return }
                value = newValue
            }
            .onChange(of: value) { _, newValue in
                guard centredValue != newValue else { return }
                withAnimation(.snappy(duration: 0.22)) { centredValue = newValue }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: Self.height)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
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
