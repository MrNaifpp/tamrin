import Foundation
import Supabase

struct MatchAwardPlayer: Codable, Identifiable, Equatable {
    let id: UUID
    var userId: UUID?
    let name: String
    var position: String = ""
    var portraitURL: String?
    var avatarURL: String?
    /// One of the thirteen Saudi regions (`sa-01`…), stored with the
    /// nomination. Awards from before players had a hometown carry only
    /// this, and the walkout's map closes in on the region instead.
    var regionId: String?
    /// The place he put on his profile. The walkout's map lands on it. The
    /// winner's carries its border (`hometown.boundary`) once the result is
    /// out; everyone else's comes without.
    var hometown: Hometown?
    var votes: Int?
    /// Set on the winner only, from `MatchAward.winnerBoost`: what this award
    /// added to his card. The walkout counts up from the overall before it.
    var awardBoost: MatchAwardBoostResult?
    /// What he has to finish before he can stand in a vote. Told to the
    /// organizer alone, and only until the vote is out. Nil on a server that
    /// does not hold votes back.
    var needsCard: Bool?
    var needsPlace: Bool?

    var isMissingSomething: Bool { needsCard == true || needsPlace == true }

    /// The region he is filed under: the one stored with the nomination,
    /// else the one his hometown falls in.
    var mapRegionId: String? { regionId ?? hometown?.regionId }
    /// What he is said to be from, in one word: his own name for the place,
    /// else the region. (`WalkoutPlace` decides what the map itself shows.)
    var placeLabel: String? { hometown?.name ?? SaudiRegionMap.label(for: mapRegionId) }
}

/// One per teammate: an emoji, a short note, or both.
struct MatchAwardCheer: Codable, Identifiable, Equatable {
    let userId: UUID
    let name: String
    var avatarURL: String?
    var emoji: String?
    var note: String?
    var updatedAt: Date?
    var id: UUID { userId }

    /// The ready ones. Any other can be picked too, from the sheet that opens
    /// on `offered`.
    static let emoji = ["👏", "🔥", "🐐", "💪", "😂", "❤️"]
    static let offered = emoji + ["👑", "🏆", "🥇", "⭐", "💯", "🎯", "🚀", "🫡", "🤩", "😎", "🙌", "🎉"]
    static let maximumLength = 60
}

struct MatchAward: Codable, Identifiable {
    /// `announcing`: voting has closed and the server has not announced the
    /// winner yet. It does within a minute. Nothing is revealed before then.
    enum Status: String, Codable { case unavailable, nomination, open, announcing, closed }
    let eventId: UUID
    let title: String
    var status: Status
    var canNominate: Bool
    var canVote: Bool
    var players: [MatchAwardPlayer]
    var closesAt: Date?
    var totalVotes: Int?
    var myVoteId: UUID?
    var votedCount: Int?
    var voterCount: Int?
    /// Decided on the server: most votes, and a tie goes to whoever got there first.
    var winnerId: UUID?
    /// What the award added to the winner's card, once the result is out.
    /// Nil for a guest, a winner nobody has rated, or an older server.
    var winnerBoost: MatchAwardBoostResult?
    var canCheer: Bool?
    var cheers: [MatchAwardCheer]?
    var myCheer: MyCheer?
    struct MyCheer: Codable, Equatable { var emoji: String?; var note: String? }
    /// The three are named and the vote waits for one of them to finish his
    /// card or his place. The status is still `nomination`, `players` is the
    /// three, and only the organizer is told.
    var waiting: Waiting?
    struct Waiting: Codable, Equatable {
        /// When the organizer hears who has not finished.
        var deadline: Date
        /// When the vote goes out whoever is missing.
        var opensAt: Date
    }
    /// I am one of the three. Told only while the vote waits; with no `todo`
    /// it waits for the other two.
    var isNominated: Bool?
    /// What I am missing myself, while the vote waits for me.
    var todo: Missing?
    struct Missing: Codable, Equatable { var needsCard: Bool; var needsPlace: Bool }
    var id: UUID { eventId }
    /// No longer news: nobody can congratulate him any more, three days after
    /// the vote. A result never expires, and from here on the session says
    /// outright who won it.
    var isHistory: Bool { status == .closed && canCheer != true }
    var winner: MatchAwardPlayer? {
        guard status == .closed, let winnerId,
              var player = players.first(where: { $0.id == winnerId }) else { return nil }
        player.awardBoost = winnerBoost ?? player.awardBoost
        return player
    }
    var actionTitle: String {
        switch status {
        case .nomination: return String(localized: "رشّح نجوم المباراة")
        case .open: return myVoteId == nil ? String(localized: "صوّت لرجل المباراة") : String(localized: "صوتك محفوظ")
        case .announcing: return String(localized: "نعلن رجل المباراة…")
        case .closed: return String(localized: "نتيجة رجل المباراة")
        case .unavailable: return String(localized: "رجل المباراة")
        }
    }
}

/// A vote that is waiting for me: I am one of its three and my card or my
/// place is missing.
struct MatchAwardTodo: Codable, Equatable, Identifiable {
    let eventId: UUID
    let title: String
    var needsCard: Bool
    var needsPlace: Bool
    /// The quarter of an hour I have. After it the organizer is told.
    let deadline: Date
    /// When the vote goes out without me.
    let opensAt: Date
    /// It already has. What I finish now still reaches the ballot, but nobody
    /// is held up by me any more.
    var isOpen: Bool
    var id: UUID { eventId }

    var needsNothing: Bool { !needsCard && !needsPlace }
}

/// Whether a result's reveal has been watched on this phone. It plays once for
/// each session, and until then the session's page does not give him away.
enum MatchAwardReveal {
    static func isWatched(_ eventID: UUID) -> Bool { UserDefaults.standard.bool(forKey: key(eventID)) }
    static func markWatched(_ eventID: UUID) { UserDefaults.standard.set(true, forKey: key(eventID)) }
    static func forget(_ eventID: UUID) { UserDefaults.standard.removeObject(forKey: key(eventID)) }
    private static func key(_ eventID: UUID) -> String { "matchAward.walkoutSeen.\(eventID)" }
}

@MainActor
final class MatchAwardService {
    static let shared = MatchAwardService()
    private var client: SupabaseClient { SupabaseClientManager.shared.client }
    var currentUserID: UUID? { client.auth.currentUser?.id }

    /// The results read since the app opened. A winner never changes, so a
    /// session opened again names him at once.
    private var results: [UUID: MatchAward] = [:]
    func known(_ eventID: UUID) -> MatchAward? {
        #if DEBUG
        if eventID == HomeDebugMemberFixture.matchAwardEventID { return MatchAwardModel.scenarioModel.award }
        #endif
        return results[eventID]
    }

    func get(_ eventID: UUID) async throws -> MatchAward {
        #if DEBUG
        if HomeDebugMemberFixture.isEnabled, let award = HomeDebugMemberFixture.award(of: eventID) { return award }
        #endif
        let award = try await call("get_match_award", params: ["p_event_id": .string(eventID.uuidString)])
        if award.status == .closed { results[eventID] = award }
        return award
    }
    func inbox() async throws -> [MatchAward] {
        let response = try await client.rpc("get_my_match_awards").execute()
        return try EventService.makePostgresDecoder().decode([MatchAward].self, from: response.data)
    }
    /// The vote I am holding back, or nil. It throws when the answer did not
    /// come, which is not the same thing: a flow already open stays open.
    func todo() async throws -> MatchAwardTodo? {
        #if DEBUG
        if HomeDebugMemberFixture.isEnabled { return MatchAwardModel.scenarioModel.demoTodo() }
        #endif
        let client = client
        do {
            let data = try await within(seconds: 8) { try await client.rpc("my_match_award_todo").execute().data }
            guard !data.isEmpty else { return nil }
            return try EventService.makePostgresDecoder().decode(MatchAwardTodo?.self, from: data)
        } catch let error as PostgrestError where error.code == "PGRST202" {
            // A server that holds no vote back has none waiting for me.
            return nil
        }
    }
    /// Each nominee's place comes from his own profile, filled in by the
    /// server when the candidates are written.
    ///
    /// `p_wait` holds the vote until the three have a card and a place. The
    /// server only does it when asked, because a version of the app without
    /// the nominee's flow would leave him no way to finish. A server that does
    /// not know the word yet opens the vote at once, as it always did.
    func nominate(_ eventID: UUID, players: [UUID]) async throws -> MatchAward {
        var params: [String: AnyJSON] = [
            "p_event_id": .string(eventID.uuidString),
            "p_participant_ids": .array(players.map { .string($0.uuidString) })
        ]
        do {
            params["p_wait"] = .bool(true)
            return try await call("nominate_match_award", params: params)
        } catch let error as PostgrestError where error.code == "PGRST202" {
            params["p_wait"] = nil
            return try await call("nominate_match_award", params: params)
        }
    }
    func cheer(_ eventID: UUID, emoji: String?, note: String?) async throws -> MatchAward {
        try await call("cheer_match_award", params: [
            "p_event_id": .string(eventID.uuidString),
            "p_emoji": emoji.map(AnyJSON.string) ?? .null,
            "p_note": note.map(AnyJSON.string) ?? .null
        ])
    }
    func vote(_ eventID: UUID, player: UUID) async throws -> MatchAward {
        try await call("vote_match_award", params: [
            "p_event_id": .string(eventID.uuidString), "p_participant_id": .string(player.uuidString)
        ])
    }
    private func call(_ name: String, params: [String: AnyJSON]) async throws -> MatchAward {
        let client = client
        let data = try await within(seconds: 15) { try await client.rpc(name, params: params).execute().data }
        return try EventService.makePostgresDecoder().decode(MatchAward.self, from: data)
    }
}
