#if DEBUG
import Foundation
import UIKit

/// In fixture mode the upcoming shelf holds only these: one exercise per new
/// feature, each named for what it lets you try. Man of the match needs a
/// match that has already ended, so it stays on the past shelf
/// (`matchAwardOccurrence`).
///
/// Each one reuses an existing fixture id rather than minting a new one, so
/// everything already keyed on those ids carries over unchanged: the pinned
/// art, the photographed rosters, local lineup talk and registration reactions.
extension HomeDebugMemberFixture {
    /// Football ratings in the member group: five players with a card and ten
    /// without, between them every state a rating can be in at launch (closed
    /// until I rate, rated by nobody, already rated by me).
    static func ratingTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: eventID,
            title: "تجربة: تقييم اللاعبين",
            startAt: tryoutEvening(daysAhead: 1, from: referenceDate),
            locationName: "ملعب النخيل",
            capacity: 18,
            price: 0,
            isCancelled: false,
            artIndex: 2,
            isRecurring: false,
            templateId: templateID,
            paymentMethodIds: [],
            publishedAt: referenceDate,
            memberResponse: .invited
        )
    }

    // MARK: Players with a card

    /// The three players the app ships a card portrait for (the man-of-the-match
    /// demo's photos). They lead the rating tryout's roster, so the bubbles on
    /// Home wear faces and opening one shows his card rather than an initial.
    private static let cardPlayers: [(id: UUID, name: String, position: String, asset: String,
                                      scores: PlayerRatingScores)] = [
        (UUID(uuidString: "F3B00000-0000-4000-8000-000000000500")!, "أحمد رشوان", "دفاع",
         "MatchAwardDemoAhmed",
         PlayerRatingScores(pace: 71, passing: 61, shooting: 63, stamina: 78, defending: 89, awareness: 63)),
        (UUID(uuidString: "F3B00000-0000-4000-8000-000000000501")!, "لؤي الزهراني", "حارس",
         "MatchAwardDemoLoai",
         PlayerRatingScores(pace: 81, passing: 86, shooting: 91, stamina: 77, defending: 62, awareness: 85)),
        (UUID(uuidString: "F3B00000-0000-4000-8000-000000000502")!, "مراد الجهني", "وسط",
         "MatchAwardDemoMorad",
         PlayerRatingScores(pace: 90, passing: 82, shooting: 84, stamina: 81, defending: 71, awareness: 83))
    ]

    static var cardPlayerNames: [String] { cardPlayers.map(\.name) }

    /// The card players as members of the group I run, where they are
    /// registered for only one of its sessions: their cards have to open from
    /// the member list of every other one too.
    static var cardTeamMembers: [FeedTeamMember] {
        cardPlayers.map { player in
            FeedTeamMember(id: player.id, displayName: player.name, role: .member, isPending: false,
                           avatarUrl: cardImageURL(asset: player.asset), position: player.position,
                           playerCardURL: cardImageURL(asset: player.asset))
        }
    }

    static func isCardPlayer(_ id: UUID) -> Bool {
        cardPlayers.contains { $0.id == id } || isRatingStatePlayer(id)
    }

    /// The crowd average a card player starts with: his card's own numbers,
    /// from four raters (see `crowdRatings(around:)` for why four). The two
    /// silhouette players answer for themselves, one of them with nobody's.
    static func cardPlayerRatings(for id: UUID) -> [PlayerRatingScores]? {
        if let ratings = ratingStateSeededRatings(for: id) { return ratings }
        guard let player = cardPlayers.first(where: { $0.id == id }) else { return nil }
        return crowdRatings(around: player.scores)
    }

    /// The rating tryout's roster: the three photographed card players, the
    /// two silhouette ones (HomeDebugMemberFixture+RatingStates.swift), then
    /// the usual ten.
    static func ratingTryoutRoster(referenceDate: Date = .now) -> [FeedMember] {
        let withCards = cardPlayers.enumerated().map { index, player in
            let card = cardImageURL(asset: player.asset)
            return FeedMember(
                id: player.id,
                name: player.name,
                status: .registered,
                userId: player.id,
                // Registered first, a day before anyone else: the Home card
                // shows the first nine to register, so this keeps their faces on it.
                joinedAt: referenceDate.addingTimeInterval(Double(index) * 1800 - 2 * 86_400),
                avatarUrl: card,
                playerCardURL: card,
                position: player.position
            )
        }
        return withCards
            + ratingStateMembers(referenceDate: referenceDate, after: withCards.count)
            + roster(referenceDate: referenceDate)
    }

    /// Avatars and published cards are read from a URL, and an asset in the
    /// catalog has none, so each portrait is written to Caches once and
    /// referenced from there.
    private static func cardImageURL(asset: String) -> String? {
        demoPicture("\(asset).png") { UIImage(named: asset)?.pngData() }?.absoluteString
    }

    /// A card player's profile picture: the one a real profile takes from its
    /// card (`CardPhoto`), his face in the middle. Nil for everybody else.
    static func cardPlayerPhoto(named name: String) async -> URL? {
        guard let asset = cardPlayers.first(where: { $0.name == name })?.asset else { return nil }
        return await Task.detached(priority: .userInitiated) {
            demoPicture("\(asset)-photo.jpg") { UIImage(named: asset).flatMap(PlayerPortraitLayout.profilePhoto) }
        }.value
    }

    /// The file a demo picture is kept in, made the first time it is asked for.
    nonisolated static func demoPicture(_ name: String, make: () -> Data?) -> URL? {
        guard let base = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("DemoCards", isDirectory: true) else { return nil }
        let file = base.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: file.path) {
            guard let data = make() else { return nil }
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        }
        return file
    }

    /// The lineup already split into two sides, with its thoughts and
    /// reactions. Free, so nothing about money sits in front of the lineup.
    static func lineupTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: paidMemberEventID,
            title: "تجربة: التشكيلة ونقاشها",
            startAt: tryoutEvening(daysAhead: 2, from: referenceDate),
            locationName: "ملعب الندى",
            capacity: 16,
            price: 0,
            isCancelled: false,
            artIndex: 3,
            isRecurring: false,
            templateId: paidMemberTemplateID,
            paymentMethodIds: [],
            publishedAt: referenceDate
        )
    }

    /// The paid exercise's sixteen, every seat simply registered: the payment
    /// states that roster exists to show have nothing to do with the lineup.
    static func lineupTryoutRoster(currentUserID: UUID?, profileName: String) -> [FeedMember] {
        paidMemberRoster(currentUserID: currentUserID, profileName: profileName).map {
            var member = $0
            member.status = .registered
            return member
        }
    }

    /// Volleyball's own six attributes, on a roster where everyone wears a photo.
    /// Its twelve players also make the lineup two full sixes, the court that
    /// trading places is tried on. Two seats stay free so the card does not
    /// read as full.
    static func volleyRatingTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: volleyOpenEventID,
            title: "تجربة: تقييم لاعبي الطائرة",
            startAt: tryoutEvening(daysAhead: 3, from: referenceDate),
            locationName: "شاطئ نصف القمر",
            capacity: 14,
            price: 0,
            isCancelled: false,
            artIndex: 1,
            isRecurring: false,
            templateId: nil,
            paymentMethodIds: [],
            publishedAt: referenceDate
        )
    }

    /// Reacting to who registered, and teammates' player cards, on a roster
    /// of photographs.
    static func reactionsTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: basketEventID,
            title: "تجربة: كروت اللاعبين",
            startAt: tryoutEvening(daysAhead: 4, from: referenceDate),
            locationName: "صالة الروابي",
            capacity: 10,
            price: 0,
            isCancelled: false,
            artIndex: 3,
            isRecurring: false,
            templateId: nil,
            paymentMethodIds: [],
            publishedAt: referenceDate
        )
    }

    /// 8:30 in the evening, `daysAhead` days from today, so the tryouts sit on
    /// the shelf in the order above.
    private static func tryoutEvening(daysAhead: Int, from date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .tamrin
        let day = calendar.date(byAdding: .day, value: daysAhead, to: date) ?? date
        return calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
    }
}
#endif
