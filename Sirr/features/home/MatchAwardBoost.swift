import Foundation

/// What one man-of-the-match award did to the winner's card: the bonus put on
/// each of his six attributes, and his overall just before and just after.
/// The server records it when the winner is announced
/// (`record_match_award_boost`, migration 20261219100000) and `get_match_award`
/// returns it as `winnerBoost`.
struct MatchAwardBoostResult: Codable, Equatable {
    var bonus: Int
    var overallBefore: Int
    var overallAfter: Int

    /// How far the card moved. Less than `bonus` only when 99 stopped it.
    var lift: Int { max(0, overallAfter - overallBefore) }
}

/// The man-of-the-match boost, like an in-form card. The same rules as
/// `record_match_award_boost` and `match_award_boosted` on the server; the
/// two must be changed together. The app reads boosted numbers from the
/// rating RPCs, so only the DEBUG fixtures compute with this.
///
/// * Tier by the overall shown before the award: up to 78 is +4, 79 to 88 is
///   +2, 89 and up is +1.
/// * The bonus goes on every attribute, so the overall rises by the same
///   amount. Nothing is pushed past 99, and nothing is ever lowered.
/// * Awards stack, each tiered on the already boosted overall.
/// * A new award always lands above the last award's card: at least that
///   overall + 1, capped at 99, by growing this award's bonus.
enum MatchAwardBoost {
    static let ceiling = 99

    /// The tier alone.
    static func bonus(forOverall overall: Int) -> Int {
        switch overall {
        case ...78: 4
        case 79...88: 2
        default: 1
        }
    }

    /// One displayed number with the bonus on top.
    static func boosted(_ value: Int, by bonus: Int) -> Int {
        max(value, min(ceiling, value + bonus))
    }

    /// The award a winner gets now.
    ///
    /// - Parameters:
    ///   - baseOverall: his peer-average overall alone.
    ///   - earnedBonus: everything he has won before, in this group and sport.
    ///   - lastAwardOverall: the overall his last award left him on, if any.
    static func award(baseOverall: Int, earnedBonus: Int = 0,
                      lastAwardOverall: Int? = nil) -> MatchAwardBoostResult {
        let before = boosted(baseOverall, by: earnedBonus)
        var bonus = bonus(forOverall: before)
        if let lastAwardOverall {
            let required = min(ceiling, lastAwardOverall + 1)
            if baseOverall + earnedBonus + bonus < required {
                bonus = required - (baseOverall + earnedBonus)
            }
        }
        return MatchAwardBoostResult(bonus: bonus, overallBefore: before,
                                     overallAfter: boosted(baseOverall, by: earnedBonus + bonus))
    }

    /// The six of one sport, each with the bonus on top.
    static func apply(_ bonus: Int, to scores: PlayerRatingScores,
                      sport: RatingSport = .football) -> PlayerRatingScores {
        guard bonus > 0 else { return scores }
        var lifted = scores
        for attribute in sport.attributes {
            lifted[attribute] = boosted(scores[attribute], by: bonus)
        }
        return lifted
    }
}
