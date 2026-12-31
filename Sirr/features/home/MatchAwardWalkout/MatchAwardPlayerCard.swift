import SwiftUI
import UIKit

/// A nominee's rating, from the workspace's ratings or the demo's fixed numbers.
struct MatchAwardPlayerStats: Equatable {
    var overall: Int
    var scores: PlayerRatingScores
    var isKnown: Bool
    /// How far this man-of-the-match award lifted his overall. Already in
    /// `overall` and `scores`; the walkout counts up through it.
    var boost: Int = 0

    /// His overall before the award.
    var overallBeforeBoost: Int { overall - boost }

    static let unknown = MatchAwardPlayerStats(overall: 50, scores: .neutral, isKnown: false)

    static func demoAsset(for player: MatchAwardPlayer, isDemo: Bool) -> String? {
        guard isDemo else { return nil }
        switch player.name {
        case "أحمد رشوان": return "MatchAwardDemoAhmed"
        case "لؤي الزهراني": return "MatchAwardDemoLoai"
        case "مراد الجهني": return "MatchAwardDemoMorad"
        default: return nil
        }
    }

    /// The demo's fixed numbers, with the award on top for its winner: the
    /// fixture has no server to add it.
    static func demo(for player: MatchAwardPlayer, isDemo: Bool) -> MatchAwardPlayerStats? {
        guard var stats = demoBase(for: player, isDemo: isDemo) else { return nil }
        if let award = player.awardBoost {
            stats.scores = MatchAwardBoost.apply(award.bonus, to: stats.scores)
            stats.overall = MatchAwardBoost.boosted(stats.overall, by: award.bonus)
            stats.boost = max(0, stats.overall - award.overallBefore)
        }
        return stats
    }

    /// The demo's numbers as its teammates rated them, before any award.
    static func demoBase(for player: MatchAwardPlayer, isDemo: Bool) -> MatchAwardPlayerStats? {
        switch demoAsset(for: player, isDemo: isDemo) {
        case "MatchAwardDemoAhmed":
            return .init(overall: 74, scores: PlayerRatingScores(pace: 71, passing: 61, shooting: 63, stamina: 78, defending: 89, awareness: 63), isKnown: true)
        case "MatchAwardDemoLoai":
            return .init(overall: 82, scores: PlayerRatingScores(pace: 81, passing: 86, shooting: 91, stamina: 77, defending: 62, awareness: 85), isKnown: true)
        case "MatchAwardDemoMorad":
            return .init(overall: 82, scores: PlayerRatingScores(pace: 90, passing: 82, shooting: 84, stamina: 81, defending: 71, awareness: 83), isKnown: true)
        default:
            return nil
        }
    }

    @MainActor
    static func load(for player: MatchAwardPlayer, workspaceID: UUID?, isDemo: Bool) async -> MatchAwardPlayerStats {
        if let demo = demo(for: player, isDemo: isDemo) { return demo }
        guard !isDemo, let workspaceID, let userID = player.userId,
              let rating = try? await RatingService.shared.getPlayerRating(workspaceId: workspaceID, userId: userID)
        else { return .unknown }
        // The server's numbers already carry the award.
        let overall = rating.averageOverall ?? 50
        return .init(overall: overall, scores: rating.average ?? .neutral,
                     isKnown: rating.average != nil,
                     boost: rating.average == nil ? 0 : min(player.awardBoost?.lift ?? 0, overall))
    }
}

/// The picture on a player's card, as he placed it.
enum MatchAwardPortrait {
    /// His own phone holds the card he saved; everyone else's fetches the one
    /// he published and keeps it. Nothing is made or changed on the way: this
    /// is the same picture `PlayerDetailsSheet` shows. Nil for a player who
    /// has made no card.
    @MainActor
    static func image(for player: MatchAwardPlayer, isDemo: Bool) async -> UIImage? {
        if let own = held(for: player, isDemo: isDemo) { return own }
        guard let url = player.portraitURL.flatMap(URL.init(string:)) else { return nil }
        return await RemoteCardImage.image(for: url)
    }

    /// Whatever needs no waiting: the demo's own art, or the card saved here.
    @MainActor
    static func held(for player: MatchAwardPlayer, isDemo: Bool) -> UIImage? {
        if let asset = MatchAwardPlayerStats.demoAsset(for: player, isDemo: isDemo) { return UIImage(named: asset) }
        if let own = PlayerCardLibrary.shared.portrait(for: player.userId) { return own }
        #if DEBUG
        // Demo portraits stay in the bundle and never generate paid images.
        if let url = player.avatarURL.flatMap(URL.init(string:)), url.isFileURL {
            return UIImage(contentsOfFile: url.path)
        }
        #endif
        return nil
    }

    /// The demo's art is a bare cutout, so it is told where to stand. A saved
    /// card is the full canvas and places itself.
    static func placement(for player: MatchAwardPlayer, isDemo: Bool) -> CGRect? {
        MatchAwardPlayerStats.demoAsset(for: player, isDemo: isDemo) == nil
            ? nil : CGRect(x: 0.1, y: 0.045, width: 0.8, height: 0.875)
    }
}

/// A nominee's card while the vote is on, or only his picture as the page's
/// backdrop. The winner's card is drawn by the walkout.
struct MatchAwardPlayerCard: View {
    let player: MatchAwardPlayer
    var workspaceID: UUID?
    var isDemo = false
    var backgroundOnly = false
    @State private var portrait: UIImage?
    @State private var stats: MatchAwardPlayerStats?

    var body: some View {
        card
            .task(id: "\(player.id)\(player.portraitURL ?? "")") {
                portrait = await MatchAwardPortrait.image(for: player, isDemo: isDemo)
            }
            .task(id: workspaceID) {
                guard !backgroundOnly else { return }
                stats = await MatchAwardPlayerStats.load(for: player, workspaceID: workspaceID, isDemo: isDemo)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("بطاقة \(player.name)، \(PlayerCardView.positionTitle(player.position))")
    }

    @ViewBuilder
    private var card: some View {
        let picture = portrait ?? MatchAwardPortrait.held(for: player, isDemo: isDemo)
        if backgroundOnly {
            GeometryReader { proxy in
                ZStack {
                    Color(white: 0.96)
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                }
            }
        } else {
            MatchAwardCardFace(player: player,
                               stats: stats ?? MatchAwardPlayerStats.demo(for: player, isDemo: isDemo) ?? .unknown,
                               portrait: picture, isDemo: isDemo)
        }
    }
}

/// His card from what is already in hand, in either finish. The two differ in
/// `finish` and nothing else.
struct MatchAwardCardFace: View {
    let player: MatchAwardPlayer
    let stats: MatchAwardPlayerStats
    let portrait: UIImage?
    var isDemo = false
    var finish: PlayerCardView.Finish = .standard
    var lettering: Double = 1

    var body: some View {
        PlayerCardView(name: player.name, position: player.position, overall: stats.overall,
                       scores: stats.scores, portrait: portrait.map(Image.init(uiImage:)),
                       finish: finish, showsScores: stats.isKnown,
                       portraitRect: MatchAwardPortrait.placement(for: player, isDemo: isDemo),
                       lettering: lettering)
            .overlay {
                if portrait == nil, finish != .awardGround {
                    Image(systemName: "person.fill")
                        .resizable().scaledToFit()
                        .foregroundStyle(finish.isAward ? .white.opacity(0.2) : .black.opacity(0.08))
                        .padding(60).offset(y: -20).allowsHitTesting(false)
                }
            }
    }
}
