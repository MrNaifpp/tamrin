import SwiftUI

/// The last step of the card, and where a saved card opens again: the card with
/// every portrait made for him beside it, and under it the field that places
/// the chosen one.
///
/// It is one screen and not two steps. Which portrait suits him depends on how
/// it sits, so he can go back and forth between them, and each keeps the place
/// he gave it. The whole of it fits the screen without scrolling: the card has
/// to stay in view while the finger is on the field.
struct PlayerCardStudio<Card: View>: View {
    @Bindable var album: PlayerCardAlbum
    /// How many more portraits he can have made.
    let attemptsLeft: Int
    /// What went wrong with the last try, in place of the hint.
    let message: String?
    let makeAnother: () -> Void
    @ViewBuilder let card: () -> Card

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTracking = false

    private static var sizeRow: CGFloat { 44 }
    private static var sizeGap: CGFloat { 8 }
    /// A portrait's place beside the card, its ring included.
    private static var slot: CGFloat { 56 }
    private static var slotGap: CGFloat { 10 }
    /// Clear on both sides of the portraits: the card and the screen's edge.
    private static var slotMargin: CGFloat { 8 }
    private static var newLabel: CGFloat { 20 }
    /// The page's side padding, taken back for the portraits to stand in.
    private static var bleed: CGFloat { 24 }

    /// With one portrait and no tries left there is nothing to choose.
    private var showsPortraits: Bool { album.shots.count > 1 || attemptsLeft > 0 }
    private var guideHeight: CGFloat { message == nil ? 22 : 40 }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width > 560, geo.size.width > geo.size.height {
                // iPhone Duo, open: the card beside its tools.
                let half = (geo.size.width - 24) / 2
                HStack(spacing: 24) {
                    stage(width: half, cardHeight: cardHeight(width: half, room: min(geo.size.height, 460)))
                        .frame(maxHeight: .infinity)
                    tools(padWidth: min(200, half - 80))
                        .frame(width: half)
                        .frame(maxHeight: .infinity)
                }
            } else {
                let width = geo.size.width + 2 * Self.bleed
                let padWidth = geo.size.height * 0.287
                let room = geo.size.height - toolsHeight(padWidth) - 14
                VStack(spacing: 14) {
                    stage(width: width, cardHeight: cardHeight(width: width, room: room))
                        .padding(.horizontal, -Self.bleed)
                    tools(padWidth: padWidth)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Card

    /// As large as the height left for it, with the portraits' column clear on
    /// one side and the same on the other, so the card stays in the middle.
    private func cardHeight(width: CGFloat, room: CGFloat) -> CGFloat {
        let widest = width - 2 * (Self.slot + 2 * Self.slotMargin)
        return max(180, min(room, widest / PlayerCardView.aspectRatio))
    }

    private func stage(width: CGFloat, cardHeight: CGFloat) -> some View {
        let cardWidth = cardHeight * PlayerCardView.aspectRatio
        let side = (width - cardWidth) / 2
        return HStack(spacing: 0) {
            ZStack {
                if showsPortraits {
                    portraits(slot: slot(within: cardHeight)).modifier(StandsAside(active: isTracking))
                }
            }
            .frame(width: side)
            card()
                .frame(width: cardWidth, height: cardHeight)
            Color.clear.frame(width: side, height: 1)
        }
        .frame(width: width, height: cardHeight)
    }

    // MARK: Tools

    private func toolsHeight(_ padWidth: CGFloat) -> CGFloat {
        guideHeight + 10 + padWidth * PortraitPad.aspect + Self.sizeGap + Self.sizeRow
    }

    private func tools(padWidth: CGFloat) -> some View {
        let rest = CGSize(width: padWidth, height: padWidth * PortraitPad.aspect)
        let grownHeight = rest.height + Self.sizeGap + Self.sizeRow
        return VStack(spacing: 0) {
            guide
                .padding(.bottom, 10)
                .modifier(StandsAside(active: isTracking))
            PortraitPad(framing: $album.framing, isTracking: $isTracking, restSize: rest,
                        grownSize: CGSize(width: grownHeight / PortraitPad.aspect, height: grownHeight))
                // Grown, it lies over the size control, which has stepped aside.
                .zIndex(1)
            PortraitSizeControl(zoom: $album.framing.zoom)
                .frame(width: padWidth + 40)
                .padding(.top, Self.sizeGap)
                .modifier(StandsAside(active: isTracking))
        }
    }

    /// Smaller where the card is short and the portraits are many, so the
    /// column never outgrows the card.
    private func slot(within height: CGFloat) -> CGFloat {
        let count = CGFloat(album.shots.count + (attemptsLeft > 0 ? 1 : 0))
        let free = height - Self.slotGap * (count - 1) - (attemptsLeft > 0 ? Self.newLabel : 0)
        return min(Self.slot, max(40, free / max(count, 1)))
    }

    // MARK: Portraits

    private func portraits(slot: CGFloat) -> some View {
        VStack(spacing: Self.slotGap) {
            ForEach(Array(album.shots.enumerated()), id: \.element.id) { index, shot in
                portrait(shot, number: index + 1, slot: slot)
            }
            if attemptsLeft > 0 { another(slot: slot) }
        }
    }

    private func portrait(_ shot: PlayerCardShot, number: Int, slot: CGFloat) -> some View {
        let isSelected = shot.id == album.selectedID
        return Button {
            guard !isSelected else { return }
            Haptics.selection()
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { album.select(shot.id) }
        } label: {
            ZStack {
                if let headshot = album.headshot(shot.id) {
                    Image(uiImage: headshot).resizable().scaledToFill()
                }
            }
            .frame(width: slot - 10, height: slot - 10)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .opacity(isSelected ? 1 : 0.62)
            .padding(5)
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(.white, lineWidth: 2.5)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected ? 1 : 0.9)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "الصورة \(number) من \(album.shots.count)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("portrait-\(number)")
    }

    /// The next empty place, for as long as he has a try to fill it. How many
    /// are left is told on the step it opens, where one is about to be spent.
    private func another(slot: CGFloat) -> some View {
        Button(action: makeAnother) {
            VStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: slot - 10, height: slot - 10)
                    .background(TamrinCard.fill, in: .rect(cornerRadius: 14, style: .continuous))
                Text("صورة جديدة")
                    .font(TamrinFont.font(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "المحاولات المتبقية: \(attemptsLeft.tamrinNumber)"))
        .accessibilityIdentifier("portrait-another")
    }

    // MARK: Guide

    /// What the field does, until he has used it; then the way back, which is
    /// small enough to be only words.
    private var guide: some View {
        ZStack {
            if let message {
                Text(message)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else if album.framing != .home {
                Button("إرجاع للموضع الأصلي") {
                    Haptics.click(intensity: 1)
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { album.framing = .home }
                }
                .buttonStyle(ReturnButtonStyle())
                .accessibilityIdentifier("portrait-reset")
                .transition(.blurReplace)
            } else {
                Text("مرّر إصبعك على النقاط والصورة تتحرك معك")
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .transition(.blurReplace)
            }
        }
        .font(TamrinFont.font(size: 14, weight: .medium))
        .minimumScaleFactor(0.7)
        .frame(height: guideHeight)
        .animation(.smooth(duration: 0.25), value: album.framing == .home)
    }
}

/// Bare words with room around them for a finger.
private struct ReturnButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(.rect)
    }
}

/// Everything but the card and the field leaves while the finger is down.
private struct StandsAside: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .blur(radius: active && !reduceMotion ? 6 : 0)
            .allowsHitTesting(!active)
    }
}
