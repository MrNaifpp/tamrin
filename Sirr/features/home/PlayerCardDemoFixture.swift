#if DEBUG
import UIKit

/// An upcoming exercise whose roster carries three players with finished
/// cards, so a card and the rating on it can be opened straight from the
/// players list. The three portraits are the bundled man-of-the-match demo
/// cutouts; nothing is generated or uploaded.
extension HomeDebugMemberFixture {
    static let cardsEventID = UUID(uuidString: "E3B00000-0000-4000-8000-000000000026")!

    private static let cardsSeed: [(name: String, position: String, asset: String?)] = [
        ("لؤي الزهراني", "هجوم", "MatchAwardDemoLoai"),
        ("أحمد رشوان", "دفاع", "MatchAwardDemoAhmed"),
        ("مراد الجهني", "وسط", "MatchAwardDemoMorad"),
        ("فيصل العنزي", "حارس", nil),
        ("سعد القرني", "دفاع", nil),
        ("هشام البقمي", "وسط", nil),
        ("طلال الرشيدي", "هجوم", nil),
        ("وليد المالكي", "وسط", nil)
    ]

    /// The crowd's rating for the three card players, so the card opens on the
    /// same numbers the walkout shows.
    private static let cardsScores: [PlayerRatingScores] = [
        PlayerRatingScores(pace: 81, passing: 86, shooting: 91, stamina: 77, defending: 62, awareness: 85),
        PlayerRatingScores(pace: 71, passing: 61, shooting: 63, stamina: 78, defending: 89, awareness: 63),
        PlayerRatingScores(pace: 90, passing: 82, shooting: 84, stamina: 81, defending: 71, awareness: 83)
    ]

    static func cardsPlayerID(at index: Int) -> UUID {
        UUID(uuidString: String(format: "F3B00000-0000-4000-8000-%012d", 400 + index))!
    }

    static func cardsPlayerIndex(_ id: UUID) -> Int? {
        cardsSeed.indices.first { cardsPlayerID(at: $0) == id }
    }

    static func cardsOccurrence(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(id: cardsEventID, title: "تجربة بطاقات اللاعبين",
                       startAt: referenceDate.addingTimeInterval(26 * 3600),
                       locationName: "ملعب الرواد", capacity: 12, price: 0,
                       isCancelled: false, artIndex: 2, isRecurring: false,
                       publishedAt: referenceDate.addingTimeInterval(-3600))
    }

    static func cardsRoster(referenceDate: Date = .now) -> [FeedMember] {
        cardsSeed.enumerated().map { index, seed in
            let id = cardsPlayerID(at: index)
            return FeedMember(id: id, name: seed.name, status: .registered, userId: id,
                              joinedAt: referenceDate.addingTimeInterval(Double(-index) * 1800 - 3600),
                              position: seed.position)
        }
    }

    static func cardsSeededRatings(for player: UUID) -> [PlayerRatingScores]? {
        guard let index = cardsPlayerIndex(player) else { return nil }
        if index < cardsScores.count { return [cardsScores[index], cardsScores[index]] }
        return (0..<2).map { rater in
            var scores = PlayerRatingScores.neutral
            for (offset, attribute) in PlayerAttribute.allCases.enumerated() {
                scores[attribute] = 52 + ((index * 13) + (offset * 17) + (rater * 9)) % 44
            }
            return scores
        }
    }

    /// The card canvas for one of the three, placed the way the walkout card
    /// places the same cutout.
    static func cardsPortrait(for id: UUID) -> UIImage? {
        guard isEnabled, let index = cardsPlayerIndex(id),
              let asset = cardsSeed[index].asset, let image = UIImage(named: asset) else { return nil }
        let canvas = PlayerPortraitLayout.size
        let slot = CGRect(x: canvas.width * 0.1, y: canvas.height * 0.045,
                          width: canvas.width * 0.8, height: canvas.height * 0.875)
        let scale = min(slot.width / image.size.width, slot.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            image.draw(in: CGRect(x: slot.midX - size.width / 2, y: slot.midY - size.height / 2,
                                  width: size.width, height: size.height))
        }
    }
}
#endif
