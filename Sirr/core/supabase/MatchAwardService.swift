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
    /// Set on the winner only, from `MatchAward.winnerAwardImageURL`; never in the JSON.
    var awardImageURL: String?
    /// Set on the winner only, from `MatchAward.winnerBoost`: what this award
    /// added to his card. The walkout counts up from the overall before it.
    var awardBoost: MatchAwardBoostResult?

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

    static let emoji = ["👏", "🔥", "🐐", "💪", "😂", "❤️"]
    static let maximumLength = 60
}

struct MatchAward: Codable, Identifiable {
    /// `announcing`: voting has closed but the result waits (up to three
    /// minutes) for the winner's man-of-the-match image. Nothing is revealed yet.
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
    /// The winner's OpenAI goal-celebration portrait, once it's made.
    var winnerAwardImageURL: String?
    /// What the award added to the winner's card, once the result is out.
    /// Nil for a guest, a winner nobody has rated, or an older server.
    var winnerBoost: MatchAwardBoostResult?
    var canCheer: Bool?
    var cheers: [MatchAwardCheer]?
    var myCheer: MyCheer?
    struct MyCheer: Codable, Equatable { var emoji: String?; var note: String? }
    var id: UUID { eventId }
    var winner: MatchAwardPlayer? {
        guard status == .closed, let winnerId,
              var player = players.first(where: { $0.id == winnerId }) else { return nil }
        player.awardImageURL = winnerAwardImageURL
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

@MainActor
final class MatchAwardService {
    static let shared = MatchAwardService()
    private var client: SupabaseClient { SupabaseClientManager.shared.client }

    func get(_ eventID: UUID) async throws -> MatchAward {
        #if DEBUG
        if HomeDebugMemberFixture.isEnabled, eventID == HomeDebugMemberFixture.matchAwardEventID,
           let award = MatchAwardModel.scenarioModel.award { return award }
        #endif
        return try await call("get_match_award", params: ["p_event_id": .string(eventID.uuidString)])
    }
    func inbox() async throws -> [MatchAward] {
        let response = try await client.rpc("get_my_match_awards").execute()
        return try EventService.makePostgresDecoder().decode([MatchAward].self, from: response.data)
    }
    /// Each nominee's place comes from his own profile, filled in by the
    /// server when the candidates are written.
    func nominate(_ eventID: UUID, players: [UUID]) async throws -> MatchAward {
        try await call("nominate_match_award", params: [
            "p_event_id": .string(eventID.uuidString),
            "p_participant_ids": .array(players.map { .string($0.uuidString) })
        ])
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
        let response = try await client.rpc(name, params: params).execute()
        return try EventService.makePostgresDecoder().decode(MatchAward.self, from: response.data)
    }
}
