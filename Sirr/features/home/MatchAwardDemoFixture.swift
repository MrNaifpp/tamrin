#if DEBUG
import Foundation

extension HomeDebugMemberFixture {
    static let matchAwardEventID = UUID(uuidString: "E3B00000-0000-4000-8000-000000000025")!
    /// v2: a journey saved before players had hometowns decodes without
    /// them, and its walkout would skip the map with nothing to say why.
    /// v3: likewise for their borders, without which it lights the region.
    /// v4: some of the players have no card or no place, and one of them is me.
    static let matchAwardStateKey = "demo.matchAward.journey.v4"

    /// My own seat in the demo's match, so I can be one of the three.
    static let matchAwardSelfID = ownerPlayerID(at: 215)
    /// Who I am, once the store has booted.
    nonisolated(unsafe) static var matchAwardSelf = (id: memberFallbackID, name: "حساب التجربة", position: "وسط")

    /// Man-of-the-match bonuses the demo handed out this session, by player.
    /// The fixture's rating backend (`HomeStore.debugRatingSummary`) adds
    /// them on top of the seeded average, as the rating RPCs do. The demo's
    /// awards are football ones.
    nonisolated(unsafe) static var matchAwardBonuses: [UUID: Int] = [:]

    static func recordMatchAwardBoost(_ boost: MatchAwardBoostResult, for userID: UUID?) {
        guard let userID else { return }
        matchAwardBonuses[userID, default: 0] += boost.bonus
    }

    static func matchAwardOccurrence(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(id: matchAwardEventID, title: "تمرين رجل المباراة",
            startAt: referenceDate.addingTimeInterval(-7800),
            endAt: referenceDate.addingTimeInterval(-600),
            locationName: "ملعب الرواد", capacity: 16, price: 0,
            isCancelled: false, artIndex: 1, isRecurring: false,
            publishedAt: referenceDate.addingTimeInterval(-86400))
    }

    static func matchAwardRoster() -> [FeedMember] {
        let names = ["لؤي الزهراني", "أحمد رشوان", "مراد الجهني", "خالد مسلمي",
                     "عبدالرحمن الخزيم", "عماد العسيري", "عبدالله الشثري", "مازن الدوسري",
                     "سلمان الحربي", "محمد القحطاني", "عمر العتيبي", "فهد الغامدي",
                     "ناصر الشهري", "بدر السبيعي", "علي الدوسري", matchAwardSelf.name]
        let positions = ["حارس", "دفاع", "وسط", "هجوم", "دفاع", "وسط", "وسط", "هجوم"]
        return names.enumerated().map { index, name in
            let id = ownerPlayerID(at: 200 + index)
            let isMe = id == matchAwardSelfID
            return FeedMember(id: id, name: name, status: .registered, userId: isMe ? matchAwardSelf.id : id,
                              joinedAt: .now.addingTimeInterval(-86400),
                              avatarUrl: isMe ? nil : DemoFaces.photo(at: index),
                              position: isMe ? matchAwardSelf.position : positions[index % 8])
        }
    }

    /// Who in the demo's match has not finished his profile: خالد has no card,
    /// عبدالرحمن no place, عماد neither. Everyone else has both, so naming the
    /// first three opens the vote at once. What I am missing myself is read
    /// from this phone when I am named.
    static let matchAwardMissing: [Int: (card: Bool, place: Bool)] = [3: (true, false), 4: (false, true), 5: (true, true)]

    /// Where the demo players say they are from: a village, towns, a
    /// neighbourhood, across several regions, so the walkout lands somewhere new.
    ///
    /// The order is what `-walkoutPlace N` counts in, so add at the end. From
    /// 6 on they are there to strain the map: a village of a few houses, a
    /// neighbourhood inside a city, an island off the coast, and the far
    /// north-west and far east corners, where the camera runs out of country.
    ///
    /// Each carries the border the picker's lookup found for it
    /// (`HometownBoundaryLookup`), saved in DemoHometownBoundaries.json so
    /// the demo needs no network: «ذي عين» and «حي السويدي» their own
    /// outline, the rest the governorate they are in.
    static let demoHometowns: [Hometown] = [
        Hometown(name: "بلجرشي", latitude: 19.8590, longitude: 41.5590),
        Hometown(name: "رجال ألمع", latitude: 18.2150, longitude: 42.2630),
        Hometown(name: "الرس", latitude: 25.8690, longitude: 43.4970),
        Hometown(name: "العُلا", latitude: 26.6080, longitude: 37.9230),
        Hometown(name: "ضرماء", latitude: 24.5970, longitude: 46.1350),
        Hometown(name: "الجموم", latitude: 21.6170, longitude: 39.6980),
        Hometown(name: "ذي عين", latitude: 19.9297, longitude: 41.4419),
        Hometown(name: "حي السويدي", latitude: 24.5890, longitude: 46.6680),
        Hometown(name: "فرسان", latitude: 16.7020, longitude: 42.1180),
        Hometown(name: "حقل", latitude: 29.2861, longitude: 34.9386),
        Hometown(name: "البطحاء", latitude: 24.1300, longitude: 51.5700)
    ].map { place in
        var place = place
        place.boundary = demoBoundaries[place.name]
        return place
    }

    /// By the demo place's name. © OpenStreetMap contributors, ODbL.
    private static let demoBoundaries: [String: HometownBoundary] = {
        guard let url = Bundle.main.url(forResource: "DemoHometownBoundaries", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode([String: HometownBoundary].self, from: data) else { return [:] }
        return file
    }()

    // MARK: Results from long ago

    private struct OldSession {
        let id: UUID
        let title: String
        let back: DateComponents
        /// Where he stands in `matchAwardRoster`, among its first three.
        let winner: Int
    }

    /// Sessions whose vote ended long ago, the oldest three years back, each
    /// with a winner of its own. A result stays on its session however old it is.
    private static let oldSessions = [
        OldSession(id: UUID(uuidString: "E3B00000-0000-4000-8000-000000000041")!, title: "تمرين الشهر الماضي",
                   back: DateComponents(month: -1), winner: 1),
        OldSession(id: UUID(uuidString: "E3B00000-0000-4000-8000-000000000042")!, title: "تمرين السنة الماضية",
                   back: DateComponents(year: -1), winner: 2),
        OldSession(id: UUID(uuidString: "E3B00000-0000-4000-8000-000000000043")!, title: "تمرين قبل 3 سنوات",
                   back: DateComponents(year: -3), winner: 0)
    ]

    static func oldAwardOccurrences(referenceDate: Date = .now) -> [FeedOccurrence] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .tamrin
        return oldSessions.enumerated().map { index, session in
            let day = calendar.date(byAdding: session.back, to: referenceDate) ?? referenceDate
            let startAt = calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
            return FeedOccurrence(id: session.id, title: session.title, startAt: startAt,
                endAt: startAt.addingTimeInterval(7200),
                locationName: "ملعب الرواد", capacity: 16, price: 0,
                isCancelled: false, artIndex: index + 1, isRecurring: false,
                publishedAt: startAt.addingTimeInterval(-3 * 86400))
        }
    }

    /// What the server would say of a demo session. Nil for a real one.
    @MainActor
    static func award(of eventID: UUID) -> MatchAward? {
        if eventID == matchAwardEventID { return MatchAwardModel.scenarioModel.award }
        if let old = oldAward(eventID) { return old }
        guard eventID.uuidString.hasPrefix("E3B00000") else { return nil }
        return MatchAward(eventId: eventID, title: "", status: .unavailable,
                          canNominate: false, canVote: false, players: [])
    }

    /// What the server says of one of them: closed, its winner named, and
    /// nobody can congratulate him any more. Nil for every other session.
    @MainActor
    static func oldAward(_ eventID: UUID) -> MatchAward? {
        guard let session = oldSessions.first(where: { $0.id == eventID }),
              let occurrence = oldAwardOccurrences().first(where: { $0.id == eventID }) else { return nil }
        let players = matchAwardRoster().prefix(3).enumerated().map { index, member in
            MatchAwardPlayer(id: member.id, userId: member.userId, name: member.name, position: member.position,
                             avatarURL: member.avatarUrl, hometown: demoHometowns[index],
                             votes: index == session.winner ? 8 : 3)
        }
        let winner = players[session.winner]
        let closedAt = occurrence.effectiveEndAt.addingTimeInterval(3600)
        return MatchAward(eventId: eventID, title: session.title, status: .closed, canNominate: false, canVote: false,
                          players: players, closesAt: closedAt, totalVotes: 14, votedCount: 14, voterCount: 16,
                          winnerId: winner.id,
                          winnerBoost: MatchAwardPlayerStats.demoBase(for: winner, isDemo: true)
                              .map { MatchAwardBoost.award(baseOverall: $0.overall) },
                          canCheer: false, cheers: MatchAwardModel.demoCheers(excluding: winner.id, before: closedAt))
    }

    // MARK: Walkout launch arguments

    /// What `-walkoutPlace` asks for.
    enum WalkoutPlaceChoice {
        case hometown(Hometown)
        /// As awards were before players had hometowns.
        case regionOnly(String)
        case nowhere
    }

    /// `-walkoutPlace N` gives the demo's winner a chosen place, so every
    /// branch of the walkout's map is one launch argument away: N inside
    /// `demoHometowns` is that place, the number after the last one (or the
    /// word `region`) is a winner with only a region, and anything past that
    /// (or `none`) is a winner with no place at all, where the map is skipped.
    static var walkoutPlaceChoice: WalkoutPlaceChoice? {
        guard let raw = UserDefaults.standard.string(forKey: "walkoutPlace") else { return nil }
        // Riyadh: big enough that the region shot is a fit, not the zoom limit.
        let region = WalkoutPlaceChoice.regionOnly("sa-01")
        if raw == "region" { return region }
        if raw == "none" { return .nowhere }
        guard let index = Int(raw), index >= 0 else { return nil }
        if index < demoHometowns.count { return .hometown(demoHometowns[index]) }
        return index == demoHometowns.count ? region : .nowhere
    }

    /// `-walkoutFrom S` starts the walkout S seconds in, replays included.
    /// Nothing skips the reveal any more, and this is how a later stage is
    /// reached while it is being tuned.
    static var walkoutStartOffset: Double { UserDefaults.standard.double(forKey: "walkoutFrom") }

    /// Where the demo's winner is from when the result is revealed.
    static func placeWalkoutWinner(_ winner: inout MatchAwardPlayer, inJourney: Bool) {
        switch walkoutPlaceChoice {
        case .hometown(let place)?:
            winner.hometown = place
            winner.regionId = nil
        case .regionOnly(let id)?:
            winner.hometown = nil
            winner.regionId = id
        case .nowhere?:
            winner.hometown = nil
            winner.regionId = nil
        case nil:
            // In the journey the winner takes the tester's own place, when he
            // has typed one in his profile: the quickest way to watch the
            // walkout land on a village only he knows.
            if inJourney, let own = HomeStore.cachedHometown { winner.hometown = own }
        }
    }

    static func matchAwardInitialState() -> MatchAward {
        MatchAward(eventId: matchAwardEventID, title: "تمرين رجل المباراة", status: .nomination,
                   canNominate: true, canVote: false, players: matchAwardRoster().map {
            MatchAwardPlayer(id: $0.id, userId: $0.userId, name: $0.name,
                             position: $0.position, avatarURL: $0.avatarUrl)
        }.enumerated().map { index, player in
            var player = player
            let missing = matchAwardMissing[index] ?? (player.id == matchAwardSelfID ? matchAwardSelfMissing : (false, false))
            player.needsCard = missing.card
            player.needsPlace = missing.place
            if !missing.place {
                player.hometown = player.id == matchAwardSelfID
                    ? HomeStore.cachedHometown : demoHometowns[index % demoHometowns.count]
            }
            return player
        })
    }
}
#endif
