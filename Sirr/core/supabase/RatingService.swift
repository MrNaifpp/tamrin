//
//  RatingService.swift
//  Sirr
//
//  Peer player ratings: read one player's rating in a workspace, and submit
//  or revise your own. See migration 20260818100000_player_ratings.sql — the
//  anonymity and membership rules live there, not here.
//

import Foundation
import Supabase
import os

private let ratingLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Sirr",
    category: "RatingService"
)

/// What one member is allowed to know about another's rating.
struct PlayerRatingSummary {
    /// The position stored on the player's own profile, verbatim — including a
    /// custom one, which the Overall still weights as a defender.
    let position: String
    /// True once the caller has rated this player. The action says rate or
    /// edit by it, and the player's page keeps the group's numbers closed
    /// until it is true. That lock is the page's: the server returns the
    /// average to any member of the group either way.
    let hasRated: Bool
    /// How many people have rated this player, whoever they are.
    let ratingsCount: Int
    /// The caller's own numbers, for the flow to reopen on.
    let mine: PlayerRatingScores?
    /// Everyone's numbers, averaged per attribute. Nil only when nobody has
    /// rated the player yet.
    let average: PlayerRatingScores?
    /// The player's rating as the sheet shows it: the crowd's, not the
    /// caller's. Taken from the server rather than recomputed from `average`,
    /// which is rounded per attribute and would blend to a slightly different
    /// number.
    let averageOverall: Int?
    /// The Overall of the caller's own rating.
    let myOverall: Int?
    var change: PlayerRatingChange? = nil

    var resolvedPosition: PlayerPosition { PlayerPosition.resolved(from: position) }

    /// Nobody has rated this player yet — a different state from "you have
    /// not rated him", and worded differently in the sheet.
    var isUnrated: Bool { ratingsCount == 0 }
}

enum SubmitRatingResult {
    case saved(PlayerRatingSummary)
    /// Nobody rates themselves.
    case isSelf
    /// The player left the group between opening the sheet and submitting.
    case notAMember
    /// The player must choose one of the app's positions before an Overall can
    /// be calculated with the correct weighting profile.
    case positionRequired
    case outOfRange
}

final class RatingService {
    static let shared = RatingService()
    private let client = SupabaseClientManager.shared.client

    /// One player's rating inside one workspace.
    func getPlayerRating(workspaceId: UUID, userId: UUID, sport: RatingSport = .football) async throws -> PlayerRatingSummary {
        let params: [String: String] = [
            "p_workspace_id": workspaceId.uuidString,
            "p_user_id": userId.uuidString
        ]

        let response = try await client
            .rpc(sport == .volleyball ? "get_volleyball_rating" : "get_player_rating", params: params)
            .execute()

        let summary = try Self.decodeSummary(response.data, sport: sport)
        ratingLogger.info(
            "API getPlayerRating succeeded (user: \(userId), rated: \(summary.hasRated), raters: \(summary.ratingsCount))"
        )
        return summary
    }

    /// Stores the caller's rating of one player, replacing their previous one.
    func submitPlayerRating(
        workspaceId: UUID,
        userId: UUID,
        scores: PlayerRatingScores,
        sport: RatingSport = .football
    ) async throws -> SubmitRatingResult {
        var params: [String: AnyJSON] = [
            "p_workspace_id": .string(workspaceId.uuidString),
            "p_user_id": .string(userId.uuidString)
        ]
        for attribute in sport.attributes {
            params["p_\(attribute.serverKey)"] = .integer(scores[attribute])
        }

        let response = try await client
            .rpc(sport == .volleyball ? "submit_volleyball_rating" : "submit_player_rating", params: params)
            .execute()

        guard
            let payload = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
            let status = payload["status"] as? String
        else {
            throw NSError(
                domain: "RatingService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "تعذر قراءة رد الخادم.")]
            )
        }

        switch status {
        case "saved":
            // The RPC returns the refreshed aggregate with the write, so the
            // sheet shows the new average without a second round trip.
            guard let rating = payload["rating"] as? [String: Any] else {
                throw NSError(
                    domain: "RatingService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: String(localized: "تعذر قراءة التقييم بعد حفظه.")]
                )
            }
            return .saved(Self.summary(from: rating, sport: sport))
        case "is_self": return .isSelf
        case "not_a_member": return .notAMember
        case "position_required": return .positionRequired
        case "out_of_range": return .outOfRange
        default:
            throw NSError(
                domain: "RatingService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "رد غير متوقع من الخادم: \(status)")]
            )
        }
    }

    // MARK: - Decoding

    private static func decodeSummary(_ data: Data, sport: RatingSport) throws -> PlayerRatingSummary {
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "RatingService",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "تعذر قراءة التقييم.")]
            )
        }
        return summary(from: payload, sport: sport)
    }

    private static func summary(from payload: [String: Any], sport: RatingSport) -> PlayerRatingSummary {
        PlayerRatingSummary(
            position: payload["position"] as? String ?? "",
            hasRated: payload["has_rated"] as? Bool ?? false,
            ratingsCount: (payload["ratings_count"] as? NSNumber)?.intValue ?? 0,
            mine: scores(from: payload["mine"], sport: sport),
            average: scores(from: payload["average"], sport: sport),
            averageOverall: overall(from: payload["average"]),
            myOverall: overall(from: payload["mine"]),
            change: change(from: payload["trend"])
        )
    }

    private static func change(from raw: Any?) -> PlayerRatingChange? {
        guard let values = raw as? [String: Any],
              let previous = values["previous_overall"] as? Int,
              let current = values["current_overall"] as? Int,
              previous != current,
              let timestamp = values["changed_at"] as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fractional = formatter.date(from: timestamp)
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = fractional ?? formatter.date(from: timestamp) else { return nil }
        return PlayerRatingChange(previousOverall: previous, currentOverall: current, changedAt: date)
    }

    private static func overall(from raw: Any?) -> Int? {
        guard
            let dictionary = raw as? [String: Any],
            let number = dictionary["overall"] as? NSNumber
        else { return nil }
        return number.intValue
    }

    /// The averages arrive as numbers Postgres already rounded, but they cross
    /// as JSON numbers rather than integers, so both are accepted.
    private static func scores(from raw: Any?, sport: RatingSport) -> PlayerRatingScores? {
        guard let dictionary = raw as? [String: Any] else { return nil }
        var scores = PlayerRatingScores.neutral
        for attribute in sport.attributes {
            guard let number = dictionary[attribute.serverKey] as? NSNumber else { return nil }
            scores[attribute] = Int(number.doubleValue.rounded())
        }
        return scores
    }
}

// MARK: - Sports a player plays

/// One sport on my profile, with my position in it if I have chosen one.
struct MySport: Decodable, Equatable {
    let sport: String
    var position: String?
}

extension RatingService {
    func mySports() async throws -> [MySport] {
        let response = try await client.rpc("get_my_sports").execute()
        return try JSONDecoder().decode([MySport].self, from: response.data)
    }

    /// Nil position adds the sport without choosing yet.
    func setMySport(_ sport: RatingSport, position: String?) async throws -> [MySport] {
        let response = try await client.rpc("set_my_sport_position", params: [
            "p_sport": AnyJSON.string(sport.rawValue),
            "p_position": position.map(AnyJSON.string) ?? .null
        ]).execute()
        return try JSONDecoder().decode([MySport].self, from: response.data)
    }

    func removeMySport(_ sport: RatingSport) async throws -> [MySport] {
        let response = try await client.rpc("remove_my_sport", params: ["p_sport": sport.rawValue]).execute()
        return try JSONDecoder().decode([MySport].self, from: response.data)
    }
}
