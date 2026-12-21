#if DEBUG
import UIKit

/// Two more card players for «تجربة: تقييم اللاعبين», one for each state the
/// photographed three cannot show at launch: a card nobody has rated, and a
/// card I have already rated.
///
/// The app ships three portraits and all three are taken, so these two wear a
/// silhouette cut from the same photographs. A card needs a figure on it, and
/// the same face under two names on one roster would read as a bug.
extension HomeDebugMemberFixture {
    private struct RatingStatePlayer {
        let id: UUID
        let name: String
        let position: String
        /// The bundled cutout his silhouette is taken from.
        let asset: String
        /// What the crowd's ratings average to. Nil: nobody has rated him.
        let crowd: PlayerRatingScores?
        /// My own rating of him, already in place at launch.
        let mine: PlayerRatingScores?
    }

    private static let ratingStatePlayers: [RatingStatePlayer] = [
        RatingStatePlayer(
            id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000510")!,
            name: "هاني العسيري", position: "دفاع", asset: "MatchAwardDemoAhmed",
            crowd: nil, mine: nil
        ),
        RatingStatePlayer(
            id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000511")!,
            name: "عادل الفيفي", position: "هجوم", asset: "MatchAwardDemoMorad",
            crowd: PlayerRatingScores(pace: 84, passing: 72, shooting: 86, stamina: 75, defending: 58, awareness: 80),
            mine: PlayerRatingScores(pace: 88, passing: 70, shooting: 83, stamina: 78, defending: 55, awareness: 82)
        )
    ]

    static func isRatingStatePlayer(_ id: UUID) -> Bool {
        ratingStatePlayers.contains { $0.id == id }
    }

    /// Nil for anyone who is not one of the two. Empty for the one nobody has
    /// rated, which is a state and not a missing answer.
    static func ratingStateSeededRatings(for id: UUID) -> [PlayerRatingScores]? {
        guard let player = ratingStatePlayers.first(where: { $0.id == id }) else { return nil }
        return player.crowd.map { crowdRatings(around: $0) } ?? []
    }

    /// What I had already submitted before this launch.
    static var ratingStateSubmittedRatings: [UUID: PlayerRatingScores] {
        var ratings: [UUID: PlayerRatingScores] = [:]
        for player in ratingStatePlayers {
            if let mine = player.mine { ratings[player.id] = mine }
        }
        return ratings
    }

    /// Four ratings that average to exactly `scores`: the same six, shifted
    /// by 4 and by 1 each way, so the four Overalls differ and still meet on
    /// the card's own number.
    ///
    /// Four, because the outlier warning stays quiet until three other people
    /// have rated a player. With two apiece, as these started, it could never
    /// be seen here.
    static func crowdRatings(around scores: PlayerRatingScores) -> [PlayerRatingScores] {
        [-4, -1, 1, 4].map { shift in
            var rating = scores
            for attribute in RatingSport.football.attributes {
                rating[attribute] = scores[attribute] + shift
            }
            return rating
        }
    }

    /// The two as roster rows, registered right behind the `count` card
    /// players already on the list so all the cards open it together.
    static func ratingStateMembers(referenceDate: Date = .now, after count: Int) -> [FeedMember] {
        ratingStatePlayers.enumerated().map { index, player in
            FeedMember(
                id: player.id,
                name: player.name,
                status: .registered,
                userId: player.id,
                joinedAt: referenceDate.addingTimeInterval(Double(count + index) * 1800 - 2 * 86_400),
                // No avatar: the row shows his initial, and the silhouette is
                // only ever seen as a card.
                playerCardURL: silhouetteCardURL(asset: player.asset),
                position: player.position
            )
        }
    }

    /// A card portrait for a player the app has no photograph of: the outline
    /// of a bundled cutout, filled flat. Written to Caches once, like the
    /// photographed cards, because a published card is read from a URL.
    private static func silhouetteCardURL(asset: String) -> String? {
        guard let base = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("DemoCards", isDirectory: true) else { return nil }
        let file = base.appendingPathComponent("\(asset)-silhouette").appendingPathExtension("png")
        if !FileManager.default.fileExists(atPath: file.path) {
            guard let cutout = UIImage(named: asset) else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let bounds = CGRect(origin: .zero, size: cutout.size)
            let data = UIGraphicsImageRenderer(size: cutout.size, format: format).pngData { context in
                cutout.draw(in: bounds)
                // Source-in keeps the cutout's alpha and replaces what is
                // inside it, so the figure's edge stays as soft as the photo's.
                UIColor(white: 0.7, alpha: 1).setFill()
                context.fill(bounds, blendMode: .sourceIn)
            }
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        }
        return file.absoluteString
    }
}
#endif
