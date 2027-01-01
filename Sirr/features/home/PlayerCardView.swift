import SwiftUI
import UIKit
import CoreText

/// Shared by the profile, player details, the man of the match and image exports.
/// Figma cSWIOqMrkJHwZpXXnrnJlM / 506:16505, in its original canvas units.
struct PlayerCardView: View {
    /// What the card is finished in: its ground, its inks and the tint of its
    /// panel, and nothing else. The portrait, the panel and every word stand
    /// in the same place at the same size in both, so the man-of-the-match
    /// card is the very card its player made. It used to be a second layout,
    /// with the picture larger and lower over a shorter panel, and a shoulder
    /// he had placed out of sight came out from behind it.
    enum Finish: Equatable {
        case standard
        /// Man of the match: green, over the engraved arrow
        /// (Figma cSWIOqMrkJHwZpXXnrnJlM / 948:29684). `glass` is what its
        /// panel shows of the picture behind it, made from `awardGround`.
        case award(glass: Image?)
        /// Everything behind the award card's panel, and nothing in front.
        case awardGround
        /// The award card before its light: only him and the panel in front
        /// of him, both nearly dark. It has no ground of its own, so the
        /// light behind him shows. Never seen outside the reveal.
        case unlit

        var isAward: Bool { if case .award = self { true } else { false } }
    }

    let name: String
    let position: String
    let overall: Int
    let scores: PlayerRatingScores
    var portrait: Image?
    var finish: Finish = .standard
    var showsScores: Bool = true
    /// Draws the card as locked: a lock where the Overall sits and a quiet
    /// capsule in place of each of the six numbers. Only the player sheet sets
    /// it, for a player I have not rated yet.
    var locksScores: Bool = false
    var change: PlayerRatingChange? = nil
    /// Optional normalized placement for a cutout source; saved portraits
    /// already contain the full canvas and keep the default behavior.
    var portraitRect: CGRect? = nil

    /// Only set on the live card in the player sheet.
    var draft: PlayerRatingDraft? = nil
    /// The sport to letter the ratings for when the position can't say yet.
    var sportHint: RatingSport? = nil
    /// How much of the card's writing shows: the bare card is drawn first,
    /// and its writing comes in after.
    var lettering: Double = 1
    /// Lets the card's maker draw the portrait's place itself, in the card's
    /// design units, with the rest of the card untouched. It is handed the
    /// placed portrait, or nothing while there is none.
    var portraitLayer: ((AnyView) -> AnyView)? = nil

    static let designSize = CGSize(width: 370.8218078613281, height: 509.8800048828125)
    static let aspectRatio = designSize.width / designSize.height
    static let cornerRadius: CGFloat = 46.352725982666
    /// How far out of focus the panel's glass puts what is behind it.
    static let glassBlur: CGFloat = 46.353
    private static let panelHeight: CGFloat = 208.5872802734375
    private static let panelTop: CGFloat = 301.29412841796875

    var body: some View {
        if finish == .unlit {
            artwork.colorMultiply(Color(red: 0.10, green: 0.155, blue: 0.12))
        } else {
            artwork
        }
    }

    private var artwork: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / Self.designSize.width,
                            proxy.size.height / Self.designSize.height)
            card
                .scaleEffect(scale, anchor: .center)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        // This is a fixed artwork composition, including its exported image.
        .environment(\.layoutDirection, .leftToRight)
        .dynamicTypeSize(.large)
    }

    @ViewBuilder
    private var card: some View {
        // Square to its corners: the glass is made from it, and a corner cut
        // out of it would be a hole in the glass.
        if finish == .awardGround { backdrop.clipped() } else { finishedCard }
    }

    private var finishedCard: some View {
        ZStack(alignment: .topLeading) {
            backdrop
            header
            statsPanel
                .offset(y: Self.panelTop)
        }
        .frame(width: Self.designSize.width, height: Self.designSize.height)
        .clipShape(.rect(cornerRadius: Self.cornerRadius, style: .continuous))
        .compositingGroup()
        // Figma's drop-shadow blur is a diameter; SwiftUI takes its radius.
        .shadow(color: .black.opacity(finish.isAward ? 0.25 : 0.05), radius: 69.529 / 2)
    }

    private var backdrop: some View {
        ZStack(alignment: .topLeading) {
            switch finish {
            case .standard: Color(white: 0.9599999785423279)
            case .award, .awardGround: MatchAwardCardGround()
            case .unlit: Color.clear
            }
            if let portraitLayer {
                // The maker has the portrait's place even before there is one.
                portraitLayer(AnyView(portrait.map { placedPortrait($0) }))
            } else if let portrait {
                placedPortrait(portrait)
            }
        }
        .frame(width: Self.designSize.width, height: Self.designSize.height)
    }

    private func placedPortrait(_ portrait: Image) -> some View {
        ZStack(alignment: .topLeading) {
            if let rect = portraitRect {
                portrait.resizable().scaledToFit()
                    .frame(width: Self.designSize.width * rect.width,
                           height: Self.designSize.height * rect.height)
                    .position(x: Self.designSize.width * rect.midX,
                              y: Self.designSize.height * rect.midY)
            } else {
                portrait
                    .resizable()
                    .frame(width: Self.designSize.width, height: Self.designSize.height)
                    .clipped()
                    .shadow(color: .black.opacity(0.05), radius: 69.529 / 2, y: 4.635)
            }
        }
        .frame(width: Self.designSize.width, height: Self.designSize.height)
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                if locksScores {
                    lockedOverall
                } else {
                    Text(showsScores && draft?.attribute == nil ? overall.tamrinNumber : "—")
                        .font(Self.font("IBMPlexSansArabic-Medium", size: 69.529))
                        .foregroundStyle(overallInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 84, height: 104, alignment: .trailing)
                        .transition(.blurReplace)
                }
            }
            .opacity(lettering)
            .offset(x: 28.969703674316406, y: 12.748406410217285)

            if let change {
                RatingChangeIndicator(change: change, compact: true, onLightArtwork: true, interactive: false)
                    .frame(width: 84)
                    .offset(x: 28.97, y: 93)
            }

            VStack(alignment: .trailing, spacing: 13.90582275390625) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(Array(nameLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(Self.nameFont)
                            .foregroundStyle(ink.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .frame(height: 42)
                    }
                }
                .frame(height: 84, alignment: .top)
                Text(displayPosition)
                    .font(Self.font("TheYearofHandicrafts-SemiBold", size: 23.176))
                    .foregroundStyle(ink.opacity(0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(height: 42)
            }
            .multilineTextAlignment(.trailing)
            .opacity(lettering)
            .frame(width: 149.487548828125, alignment: .trailing)
            .offset(x: 193.521484375, y: 22.1796875)
        }
    }

    private var nameLines: [String] {
        let parts = name.split(whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return [""] }
        return parts.count > 1 ? [String(first), parts.dropFirst().joined(separator: " ")] : [String(first)]
    }

    /// Positions are stored in Arabic («حارس», «دفاع», «وسط», «هجوم»); this is
    /// only their display. Anything else is shown as stored.
    static func positionTitle(_ position: String) -> String {
        PlayerPosition.exact(from: position)?.title ?? position
    }

    private var displayPosition: String {
        // The card's own lettering stretches «وسط» with kashida.
        position == "وسط" ? String(localized: "وســط") : Self.positionTitle(position)
    }

    private var panelShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 32.4469, bottomLeadingRadius: 0,
                               bottomTrailingRadius: 0, topTrailingRadius: 32.4469,
                               style: .continuous)
    }

    private var statsPanel: some View {
        ZStack(alignment: .topLeading) {
            // Blur the actual card backdrop. Unlike a system material, this
            // preserves the specified radius/tint and renders in ImageRenderer.
            if case .award(let glass?) = finish {
                glass
                    .resizable()
                    .frame(width: Self.designSize.width, height: Self.designSize.height)
                    .offset(y: -Self.panelTop)
            } else if finish != .unlit {
                backdrop
                    .blur(radius: Self.glassBlur)
                    .offset(y: -Self.panelTop)
            }
            panelTint
            HStack(alignment: .top, spacing: Self.columnSpacing) {
                let columns = Self.statColumns(for: sport)
                ForEach(columns.indices, id: \.self) { index in
                    statColumn(columns[index].0, columns[index].1,
                               width: Self.columnWidths[index])
                }
            }
            .offset(x: Self.gridOrigin.x, y: Self.gridOrigin.y)
        }
        .frame(width: Self.designSize.width, height: Self.panelHeight, alignment: .topLeading)
        .clipShape(panelShape)
        .background {
            panelShape
                .fill(finish.isAward ? MatchAwardStage.green.opacity(0.4) : panelTint)
                .shadow(color: .black.opacity(0.13), radius: 69.529 / 2, y: -9.271)
        }
    }

    private static let gridOrigin = CGPoint(x: 45.20747, y: 27.07135)
    private static let columnWidths: [CGFloat] = [67, 51, 50]
    private static let columnSpacing: CGFloat = 55.62328
    private static let rowSpacing: CGFloat = 23.17636
    private static let labelHeight: CGFloat = 28
    private static let numberHeight: CGFloat = 33
    private static let labelSpacing: CGFloat = 4.63527

    /// Use the artwork's actual columns, not the step number. Blocking and
    /// serving, for example, are visited in a different order on the card.
    static func center(of attribute: PlayerAttribute) -> CGPoint? {
        let columns = statColumns(for: attribute.sport)
        guard let index = columns.firstIndex(where: { $0.0 == attribute || $0.1 == attribute }) else { return nil }
        let height = labelHeight + labelSpacing + numberHeight
        let x = gridOrigin.x + columnWidths.prefix(index).reduce(0, +)
            + CGFloat(index) * columnSpacing + columnWidths[index] / 2
        let y = panelTop + gridOrigin.y + height / 2
            + (columns[index].0 == attribute ? 0 : height + rowSpacing)
        return CGPoint(x: x, y: y)
    }

    /// Both ratings centre on the column's axis, so a short label over a long
    /// one («التسديد» over «وعي كروي») still stands number under number.
    private func statColumn(_ top: PlayerAttribute, _ bottom: PlayerAttribute,
                            width: CGFloat) -> some View {
        VStack(spacing: Self.rowSpacing) {
            stat(top).frame(width: draft == nil ? nil : width)
            stat(bottom).frame(width: draft == nil ? nil : width)
        }
        .frame(width: width)
    }

    private func stat(_ attribute: PlayerAttribute) -> some View {
        let focused = draft?.attribute == attribute
        let visible = draft?.visibleAttributes.contains(attribute) ?? showsScores
        let score = scores[attribute]
        // While it is being rated, a number that has been set wears the colour
        // of its band, so the card answers the ruler under it. The card as
        // published, shared and exported keeps the artwork's ink.
        let ink: Color = draft != nil && visible
            ? RatingBand.cardColor(for: score)
            : self.ink.opacity(0.75)
        return VStack(spacing: Self.labelSpacing) {
            Text(Self.label(attribute))
                .font(TamrinFont.font(size: 18.541, weight: .medium, brandAlternates: false))
                .foregroundStyle(self.ink.opacity(0.4))
                .fixedSize()
                .frame(height: Self.labelHeight)
            ZStack {
                if locksScores {
                    lockedScore
                } else {
                    Text(visible ? score.tamrinNumber : "—")
                        .font(Self.font("IBMPlexSansArabic-SemiBold", size: 27.812))
                        .foregroundStyle(ink)
                        .fixedSize()
                        .contentTransition(.numericText(value: Double(score)))
                        .animation(focused ? .smooth(duration: 0.20) : nil, value: score)
                        .transition(.blurReplace)
                }
            }
            .frame(height: Self.numberHeight)
        }
        .opacity((draft?.attribute == nil || focused ? 1 : 0.48) * lettering)
    }

    // MARK: Finish

    /// Everything written on the card, at one strength or another.
    private var ink: Color { finish == .standard ? .black : .white }

    private var overallInk: AnyShapeStyle {
        finish == .standard ? AnyShapeStyle(Self.overallGold) : AnyShapeStyle(MatchAwardStage.paleGreen)
    }

    private var panelTint: Color {
        switch finish {
        case .standard: Color(white: 0.9895344972610474).opacity(0.8)
        case .award, .awardGround: Color(red: 16 / 255, green: 145 / 255, blue: 59 / 255).opacity(0.4)
        case .unlit: Color(red: 0.62, green: 0.78, blue: 0.70)
        }
    }

    // MARK: Locked

    // Locked and open are two branches, never one view dressed two ways.
    // While the card is locked the group's numbers are not drawn at all and
    // there is nothing for VoiceOver to read; a blur over the real digits, or
    // a cover fading across them, would show the average sharp for a few
    // frames on the way into and out of the rater's own numbers.
    //
    // The lock is drawn, not frosted: plain fills in the card's own units, so
    // it keeps its shape at any scale and never depends on a system material.
    // Each branch blur-replaces the other, which is what lets the numbers
    // arrive when the player sheet opens the lock.

    private static var overallGold: some ShapeStyle {
        Color(hex: 0xAA9252).opacity(0.65)
            .shadow(.inner(color: .black.opacity(0.25), radius: 4.635272979736328 / 2,
                           y: 1.158818244934082))
    }

    /// Where the Overall sits, in the Overall's gold.
    private var lockedOverall: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 44, weight: .semibold))
            .foregroundStyle(Self.overallGold)
            .frame(width: 84, height: 104)
            .accessibilityLabel("التقييم مقفل")
            .transition(.blurReplace)
    }

    /// Where one of the six sits: about the footprint of two digits, quiet
    /// enough that the label above it is still the thing read.
    private var lockedScore: some View {
        Capsule()
            .fill(.black.opacity(0.09))
            .frame(width: 36, height: 14)
            .accessibilityHidden(true)
            .transition(.blurReplace)
    }

    private static func label(_ attribute: PlayerAttribute) -> String { attribute.cardLabel }

    /// The sport is the position's: a volleyball position draws volleyball's six.
    private var sport: RatingSport { PlayerPosition.exact(from: position)?.sport ?? sportHint ?? .football }

    /// Three columns of two, read right to left the way the card is lettered.
    static func statColumns(for sport: RatingSport) -> [(PlayerAttribute, PlayerAttribute)] {
        switch sport {
        case .football: [(.shooting, .awareness), (.passing, .defending), (.pace, .stamina)]
        case .volleyball: [(.attacking, .courtAwareness), (.setting, .blocking), (.receiving, .serving)]
        }
    }

    private static func font(_ name: String, size: CGFloat) -> Font {
        .custom(name, fixedSize: size)
    }

    private static var nameFont: Font {
        guard let base = UIFont(name: "thmanyahsans-Bold", size: 32.447) else {
            preconditionFailure("Missing bundled player-card Thmanyah font")
        }
        let features: [[UIFontDescriptor.FeatureKey: Any]] = [
            [.type: kStylisticAlternativesType, .selector: kStylisticAltOneOnSelector],
            [UIFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureTag as String): "salt",
             UIFontDescriptor.FeatureKey(rawValue: kCTFontOpenTypeFeatureValue as String): 1]
        ]
        return Font(UIFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]),
                           size: 32.447) as CTFont)
    }
}

extension PlayerAttribute {
    /// The card's lettering, stretched with kashida.
    var cardLabel: String {
        switch self {
        case .pace: String(localized: "السرعــة")
        case .passing: String(localized: "التمريــر")
        case .shooting: String(localized: "التسديــد")
        case .stamina: String(localized: "اللياقــة")
        case .defending: String(localized: "الدفــاع")
        case .awareness: String(localized: "وعي كروي")
        case .receiving: String(localized: "الاستقبال")
        case .setting: String(localized: "الإعــداد")
        case .attacking: String(localized: "الهجــوم")
        case .blocking: String(localized: "الصــد")
        case .serving: String(localized: "الإرســال")
        case .courtAwareness: String(localized: "الوعــي")
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
