import SwiftUI
import UIKit

enum PlayerCardShareDestination: String, CaseIterable, Identifiable {
    case instagram, instagramStory, snapchatStory, whatsapp
    var id: String { rawValue }
    /// The full name, for VoiceOver.
    var title: String {
        switch self {
        case .instagram: String(localized: "إنستجرام")
        case .instagramStory: String(localized: "ستوري إنستجرام")
        case .snapchatStory: String(localized: "ستوري سناب")
        case .whatsapp: String(localized: "واتساب")
        }
    }
    /// The one word under the button; its mark says the rest.
    var caption: String {
        switch self {
        case .instagram: String(localized: "إنستجرام")
        case .instagramStory: String(localized: "ستوري")
        case .snapchatStory: String(localized: "سناب")
        case .whatsapp: String(localized: "واتساب")
        }
    }
    /// The canvas each one shows whole: a 4:5 post, a full-screen story, a square.
    var size: CGSize {
        switch self {
        case .instagram: CGSize(width: 1080, height: 1350)
        case .instagramStory, .snapchatStory: CGSize(width: 1080, height: 1920)
        case .whatsapp: CGSize(width: 1080, height: 1080)
        }
    }
    var isStory: Bool { self == .instagramStory || self == .snapchatStory }
}

/// The destination's mark, drawn in line so the four read as one set.
struct PlayerCardShareGlyph: View {
    let destination: PlayerCardShareDestination
    var side: CGFloat = 24

    private var line: CGFloat { side * 0.09 }
    private var stroke: StrokeStyle { StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round) }

    var body: some View {
        Group {
            switch destination {
            case .instagram, .instagramStory:
                ZStack {
                    RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                        .strokeBorder(lineWidth: line)
                        .padding(side * 0.04)
                    Circle().strokeBorder(lineWidth: line)
                        .frame(width: side * 0.46, height: side * 0.46)
                    Circle().frame(width: side * 0.13, height: side * 0.13)
                        .offset(x: side * 0.205, y: -side * 0.205)
                }
            case .snapchatStory:
                Ghost().stroke(style: stroke)
            case .whatsapp:
                ZStack {
                    Bubble().stroke(style: stroke)
                    Image(systemName: "phone.fill")
                        .font(.system(size: side * 0.4))
                        .offset(x: side * 0.02, y: -side * 0.02)
                }
            }
        }
        .frame(width: side, height: side)
        // A mark keeps its hand in either reading direction.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private struct Ghost: Shape {
        /// The right half, from the crown down to the middle of the hem, in a
        /// unit square; the left mirrors it.
        private static let crown = CGPoint(x: 0.5, y: 0.07)
        private static let half: [(to: CGPoint, c1: CGPoint, c2: CGPoint)] = [
            (CGPoint(x: 0.71, y: 0.30), CGPoint(x: 0.63, y: 0.07), CGPoint(x: 0.71, y: 0.16)),
            (CGPoint(x: 0.71, y: 0.42), CGPoint(x: 0.71, y: 0.34), CGPoint(x: 0.71, y: 0.38)),
            (CGPoint(x: 0.80, y: 0.47), CGPoint(x: 0.71, y: 0.45), CGPoint(x: 0.78, y: 0.44)),
            (CGPoint(x: 0.73, y: 0.54), CGPoint(x: 0.82, y: 0.50), CGPoint(x: 0.76, y: 0.52)),
            (CGPoint(x: 0.93, y: 0.72), CGPoint(x: 0.76, y: 0.63), CGPoint(x: 0.86, y: 0.69)),
            (CGPoint(x: 0.79, y: 0.79), CGPoint(x: 0.92, y: 0.76), CGPoint(x: 0.83, y: 0.76)),
            (CGPoint(x: 0.66, y: 0.84), CGPoint(x: 0.77, y: 0.85), CGPoint(x: 0.71, y: 0.82)),
            (CGPoint(x: 0.50, y: 0.93), CGPoint(x: 0.61, y: 0.86), CGPoint(x: 0.58, y: 0.93))
        ]

        func path(in rect: CGRect) -> Path {
            let side = min(rect.width, rect.height)
            func place(_ unit: CGPoint, mirrored: Bool = false) -> CGPoint {
                CGPoint(x: rect.midX + ((mirrored ? 1 - unit.x : unit.x) - 0.5) * side,
                        y: rect.midY + (unit.y - 0.5) * side)
            }
            var path = Path()
            path.move(to: place(Self.crown))
            for curve in Self.half {
                path.addCurve(to: place(curve.to), control1: place(curve.c1), control2: place(curve.c2))
            }
            let starts = [Self.crown] + Self.half.map(\.to)
            for index in Self.half.indices.reversed() {
                path.addCurve(to: place(starts[index], mirrored: true),
                              control1: place(Self.half[index].c2, mirrored: true),
                              control2: place(Self.half[index].c1, mirrored: true))
            }
            path.closeSubpath()
            return path
        }
    }

    /// A round speech bubble with its tail at the lower left.
    private struct Bubble: Shape {
        func path(in rect: CGRect) -> Path {
            let side = min(rect.width, rect.height)
            let centre = CGPoint(x: rect.midX + side * 0.02, y: rect.midY - side * 0.02)
            var path = Path()
            path.addArc(center: centre, radius: side * 0.42,
                        startAngle: .degrees(160), endAngle: .degrees(110 + 360), clockwise: false)
            path.addLine(to: CGPoint(x: rect.midX - side * 0.45, y: rect.midY + side * 0.45))
            path.closeSubpath()
            return path
        }
    }
}

/// A share tile, cut from the same cloth as the organizer's action tiles on
/// the event page (`EventActionTile`), with a drawn mark where those carry a
/// symbol. Four to a row, so it takes their tighter corner.
struct PlayerCardShareTile: View {
    let destination: PlayerCardShareDestination

    var body: some View {
        VStack(spacing: 8) {
            PlayerCardShareGlyph(destination: destination, side: 22)
                .frame(height: 24)
            Text(destination.caption)
                .font(TamrinFont.font(size: 13, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 88)
        .background(TamrinCard.fill, in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect)
    }
}

/// What leaves the app: the card alone on a solid dark ground, signed small at
/// the foot. The card is nearly white, so the ground stays out of its way.
struct PlayerCardExportView: View {
    let name: String
    let position: String
    let overall: Int
    let scores: PlayerRatingScores
    let portrait: UIImage
    let destination: PlayerCardShareDestination
    var change: PlayerRatingChange? = nil
    var sportHint: RatingSport? = nil

    private var size: CGSize { destination.size }
    /// A story's top and bottom belong to the app showing it.
    private var foot: CGFloat { destination.isStory ? 270 : size.height * 0.05 }
    private var cardWidth: CGFloat {
        let clear = destination.isStory ? 380 : foot + 86
        return min(size.width * 0.78, (size.height - 2 * clear) * PlayerCardView.aspectRatio)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(white: 0.10)
            PlayerCardView(name: name, position: position, overall: overall, scores: scores,
                           portrait: Image(uiImage: portrait), change: change, sportHint: sportHint)
                .frame(width: cardWidth, height: cardWidth / PlayerCardView.aspectRatio)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("من تطبيق تمرين")
                .font(TamrinFont.font(size: 30, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.bottom, foot)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.locale, .tamrin)
        .environment(\.layoutDirection, .tamrin)
    }

    @MainActor func image() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 1
        return renderer.uiImage
    }
}

struct PlayerCardSharePayload: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Supported native hand-off. It never pretends that merely opening an app shares media.
struct PlayerCardShareSheet: UIViewControllerRepresentable {
    let payload: PlayerCardSharePayload
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [payload.image], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}

#if DEBUG
extension PlayerCardExportView {
    /// `-playerCardShareDump` with `-demoPlayerCardSaved`: writes the four
    /// shared images to the app's temporary folder, to look at them without a
    /// share sheet.
    @MainActor static func dumpDemo() {
        guard let portrait = PlayerCardAssembly.demoPortrait else { return }
        let scores = PlayerRatingScores(pace: 71, passing: 61, shooting: 63, stamina: 78, defending: 89, awareness: 63)
        for destination in PlayerCardShareDestination.allCases {
            let view = PlayerCardExportView(name: "أحمد رشوان", position: "دفاع", overall: 78, scores: scores,
                                            portrait: portrait, destination: destination)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(destination.rawValue).png")
            try? view.image()?.pngData()?.write(to: file)
        }
    }
}
#endif
