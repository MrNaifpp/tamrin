import SwiftUI

/// The last change to the rounded group total, shared by every viewer.
/// There is deliberately no identity or individual rating in this value.
struct PlayerRatingChange: Equatable {
    let previousOverall: Int
    let currentOverall: Int
    let changedAt: Date

    var delta: Int { currentOverall - previousOverall }
    var symbol: String { delta > 0 ? "arrow.up.right" : "arrow.down.right" }
    var explanation: String {
        let amount = abs(delta).tamrinNumber
        let date = changedAt.arabicDate
        return delta > 0
            ? String(localized: "ارتفع التقييم الإجمالي بمقدار \(amount)، آخر تغيّر في \(date)")
            : String(localized: "انخفض التقييم الإجمالي بمقدار \(amount)، آخر تغيّر في \(date)")
    }
}

struct RatingChangeIndicator: View {
    let change: PlayerRatingChange
    var compact = false
    var onLightArtwork = false
    var interactive = true
    @State private var showsExplanation = false

    var body: some View {
        Group {
            if interactive {
                Button { showsExplanation = true } label: { content }
                    .buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityLabel(change.explanation)
        .alert("تغيّر التقييم", isPresented: $showsExplanation) {
            Button("حسنًا", role: .cancel) {}
        } message: {
            Text(change.explanation + "\n" + String(localized: "يعكس التغيّر في متوسط تقييمات المجموعة، وليس تقييم شخص بعينه."))
        }
    }

    private var rises: Bool { change.delta > 0 }

    /// Green up, red down, the same pair on the card's light artwork and on
    /// the dark sheet: deep enough to read on white, bright enough on black.
    private var tint: Color {
        rises
            ? Color(red: 0.13, green: 0.66, blue: 0.33)
            : Color(red: 0.89, green: 0.25, blue: 0.24)
    }

    private var content: some View {
        let size: CGFloat = compact ? 30 : 18
        // The triangle stands on the digits' baseline and is as tall as they
        // are, so up or down it spans exactly the figure beside it.
        let digitHeight = UIFont(name: TamrinFontWeight.bold.postScriptName, size: size)?.capHeight ?? size * 0.7
        return HStack(alignment: .firstTextBaseline, spacing: compact ? 7 : 5) {
            // A solid triangle with soft corners, pointing the way it moved,
            // in place of the outlined arrow glyph.
            RoundedTriangle(pointsUp: rises)
                .fill(tint)
                .frame(width: digitHeight * 1.12, height: digitHeight)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                .accessibilityHidden(true)
            Text(abs(change.delta).tamrinNumber)
                .font(TamrinFont.font(size: size, weight: .bold))
                .monospacedDigit()
            if !compact {
                Text("آخر تغيّر")
                    .font(TamrinFont.font(size: 12, weight: .medium))
            }
        }
        .foregroundStyle(tint)
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

/// An equilateral-ish triangle whose three corners are rounded, drawn as
/// lines between the edge midpoints with arcs at each corner.
struct RoundedTriangle: Shape {
    var pointsUp: Bool
    var cornerRadius: CGFloat = 3.6

    func path(in rect: CGRect) -> Path {
        let apex = CGPoint(x: rect.midX, y: pointsUp ? rect.minY : rect.maxY)
        let left = CGPoint(x: rect.minX, y: pointsUp ? rect.maxY : rect.minY)
        let right = CGPoint(x: rect.maxX, y: pointsUp ? rect.maxY : rect.minY)
        let start = CGPoint(x: (left.x + right.x) / 2, y: left.y)
        var path = Path()
        path.move(to: start)
        path.addArc(tangent1End: right, tangent2End: apex, radius: cornerRadius)
        path.addArc(tangent1End: apex, tangent2End: left, radius: cornerRadius)
        path.addArc(tangent1End: left, tangent2End: right, radius: cornerRadius)
        path.closeSubpath()
        return path
    }
}
