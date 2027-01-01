import Foundation
import Observation

@MainActor @Observable
final class MatchAwardModel {
    let eventID: UUID
    var award: MatchAward? {
        didSet {
            #if DEBUG
            if eventID == HomeDebugMemberFixture.matchAwardEventID, let award,
               let data = try? JSONEncoder().encode(award) {
                UserDefaults.standard.set(data, forKey: HomeDebugMemberFixture.matchAwardStateKey)
                Task { @MainActor in
                    NotificationCenter.default.post(name: .matchAwardDemoChanged, object: nil)
                }
            }
            #endif
        }
    }
    var isLoading = false
    var isSaving = false
    var error: String?
    var confirmation: String?
    /// What he has typed to the winner and not sent. Kept here: the field goes
    /// while the reveal plays again, and what he wrote must not go with it.
    var cheerDraft = ""
    private(set) var isDemo = false
    @ObservationIgnored private var revision = 0

    init(eventID: UUID) { self.eventID = eventID }

    func load() async {
        #if DEBUG
        if isDemo { demoTick() }
        #endif
        guard !isDemo, !isLoading, !isSaving else { return }
        let requestRevision = revision
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await MatchAwardService.shared.get(eventID)
            guard revision == requestRevision else { return }
            award = loaded
            error = nil
        } catch {
            self.error = String(localized: "تعذّر تحميل رجل المباراة. حاول مجددًا.")
        }
    }

    func nominate(_ ids: [UUID]) async {
        guard !isSaving, Set(ids).count == 3, award?.canNominate == true else { return }
        revision += 1
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            if isDemo {
                #if DEBUG
                demoNominate(ids)
                #endif
            } else {
                award = try await MatchAwardService.shared.nominate(eventID, players: ids)
            }
            // The page itself says what came of it: the vote, or the three it
            // waits for.
            confirmation = nil
            Haptics.success()
        } catch {
            isSaving = false
            await load()
            self.error = String(localized: "تعذّر نشر الترشيحات. حدّث القائمة وحاول مجددًا.")
        }
    }

    @discardableResult
    func vote(_ id: UUID) async -> Bool {
        guard !isSaving, let current = award, current.canVote,
              current.players.contains(where: { $0.id == id }) else { return false }
        guard current.closesAt.map({ $0 > .now }) != false else {
            await load()
            return false
        }
        revision += 1
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            if isDemo {
                // Change a copy, then assign once: writing `award?.votedCount`
                // while reading `award` on the same line is a simultaneous access
                // on this @Observable property and traps in Debug.
                if var updated = award {
                    if updated.myVoteId == nil { updated.votedCount = (updated.votedCount ?? 0) + 1 }
                    updated.myVoteId = id
                    award = updated
                }
            }
            else { award = try await MatchAwardService.shared.vote(eventID, player: id) }
            confirmation = String(localized: "صوتك محفوظ، واختيارك يبقى سرّيًا")
            Haptics.success()
            return true
        } catch {
            isSaving = false
            await load()
            self.error = String(localized: "تعذّر حفظ صوتك. قد يكون التصويت انتهى؛ حدّث الصفحة وحاول مجددًا.")
            return false
        }
    }

    /// Nil emoji and empty note take the cheer down. Answers with what went
    /// wrong, or nil: a note that did not go out must not close its sheet as
    /// if it had.
    @discardableResult
    func cheer(emoji: String?, note: String?) async -> String? {
        let failure = String(localized: "تعذّر إرسال التهنئة. حاول مجددًا.")
        guard !isSaving, award?.canCheer == true else { return failure }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note: String? = trimmed.isEmpty ? nil : String(trimmed.prefix(MatchAwardCheer.maximumLength))
        revision += 1
        isSaving = true
        error = nil
        defer { isSaving = false }
        let before = award
        do {
            if isDemo, var updated = award {
                #if DEBUG
                try Self.failDemoCheer()
                #endif
                var cheers = updated.cheers ?? []
                cheers.removeAll { $0.userId == Self.demoSelfID }
                if emoji != nil || note != nil {
                    cheers.insert(MatchAwardCheer(userId: Self.demoSelfID, name: String(localized: "أنت"),
                                                  emoji: emoji, note: note, updatedAt: .now), at: 0)
                    updated.myCheer = .init(emoji: emoji, note: note)
                } else {
                    updated.myCheer = nil
                }
                updated.cheers = cheers
                award = updated
            } else {
                // On the page at once. The server's answer brings the rest.
                if var shown = award {
                    shown.myCheer = emoji == nil && note == nil ? nil : .init(emoji: emoji, note: note)
                    award = shown
                }
                award = try await MatchAwardService.shared.cheer(eventID, emoji: emoji, note: note)
            }
            Haptics.selection()
            return nil
        } catch {
            isSaving = false
            award = before
            // He left before the answer came. What the server made of it is
            // read again, and there is nobody to tell.
            if Task.isCancelled {
                Task { await load() }
                return nil
            }
            await load()
            self.error = failure
            return failure
        }
    }

    /// Whose cheer in the list is mine.
    var myID: UUID? { isDemo ? Self.demoSelfID : MatchAwardService.shared.currentUserID }

    private static let demoSelfID = UUID(uuidString: "D4B00000-0000-4000-8000-0000000000FF")!

    #if DEBUG
    static let scenarioModel: MatchAwardModel = {
        let model = MatchAwardModel(eventID: HomeDebugMemberFixture.matchAwardEventID)
        model.isDemo = true
        let saved = UserDefaults.standard.data(forKey: HomeDebugMemberFixture.matchAwardStateKey)
            .flatMap { try? JSONDecoder().decode(MatchAward.self, from: $0) }
        var award = saved ?? HomeDebugMemberFixture.matchAwardInitialState()
        // A result saved on an earlier launch already has its winner placed.
        // `-walkoutPlace` on this launch moves him, so the argument works on
        // a finished journey without starting it over.
        if HomeDebugMemberFixture.walkoutPlaceChoice != nil,
           let winner = award.players.firstIndex(where: { $0.id == award.winnerId }) {
            HomeDebugMemberFixture.placeWalkoutWinner(&award.players[winner], inJourney: true)
        }
        // The fixture's rating backend lives in memory; a result saved on an
        // earlier launch puts its winner's bonus back.
        if let boost = award.winnerBoost,
           let winner = award.players.first(where: { $0.id == award.winnerId }) {
            HomeDebugMemberFixture.recordMatchAwardBoost(boost, for: winner.userId)
        }
        model.award = award
        return model
    }()

    func resetScenario() {
        guard eventID == HomeDebugMemberFixture.matchAwardEventID else { return }
        confirmation = nil
        error = nil
        HomeDebugMemberFixture.matchAwardBonuses = [:]
        demoNamedAt = nil
        // A real match is named once. This one can be named again, and its
        // next result is a surprise again.
        MatchAwardNominee.forget(eventID)
        MatchAwardReveal.forget(eventID)
        award = HomeDebugMemberFixture.matchAwardInitialState()
    }

    /// One of the demo's old sessions, or nil for any other.
    static func oldResult(_ eventID: UUID) -> MatchAwardModel? {
        guard HomeDebugMemberFixture.isEnabled, let award = HomeDebugMemberFixture.oldAward(eventID) else { return nil }
        let model = MatchAwardModel(eventID: eventID)
        model.isDemo = true
        model.award = award
        return model
    }

    static func demo() -> MatchAwardModel {
        let model = MatchAwardModel(eventID: UUID(uuidString: "D4B00000-0000-4000-8000-000000000001")!)
        model.isDemo = true
        let names = ["لؤي الزهراني", "أحمد رشوان", "مراد الجهني", "خالد مسلمي", "عبدالرحمن الخزيم", "عماد العسيري"]
        model.award = MatchAward(eventId: model.eventID, title: "تمرين ليلة الخميس", status: .nomination,
            canNominate: true, canVote: false, players: names.enumerated().map { index, name in
                MatchAwardPlayer(id: HomeDebugMemberFixture.ownerPlayerID(at: index), name: name,
                    position: index == 1 ? "دفاع" : "وسط",
                    avatarURL: HomeDebugMemberFixture.DemoFaces.photo(at: index),
                    hometown: HomeDebugMemberFixture.demoHometowns[index % HomeDebugMemberFixture.demoHometowns.count])
            })
        if ProcessInfo.processInfo.arguments.contains("-demoMatchAwardVote")
            || ProcessInfo.processInfo.arguments.contains("-demoMatchAwardResult")
            || ProcessInfo.processInfo.arguments.contains("-demoMatchAwardChosen") {
            if var updated = model.award {
                updated.players = Array(updated.players.prefix(3))
                updated.status = .open
                updated.canNominate = false
                updated.canVote = true
                updated.closesAt = Date.now.addingTimeInterval(3600)
                updated.votedCount = 3
                updated.voterCount = 6
                model.award = updated
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-demoMatchAwardChosen") {
            let chosen = model.award?.players.dropFirst().first?.id
            model.award?.myVoteId = chosen
        }
        if ProcessInfo.processInfo.arguments.contains("-demoMatchAwardResult") {
            let first = model.award?.players.first?.id
            model.award?.myVoteId = first
            model.finishDemo()
        }
        return model
    }
    func finishDemo() {
        guard isDemo, var updated = award, updated.status == .open else { return }
        updated.status = .closed
        updated.canVote = false
        updated.closesAt = .now
        for index in updated.players.indices {
            let isChosen = updated.players[index].id == updated.myVoteId
            updated.players[index].votes = isChosen ? 8 : 3
        }
        updated.totalVotes = updated.players.compactMap(\.votes).reduce(0, +)
        updated.votedCount = updated.totalVotes
        updated.winnerId = updated.myVoteId ?? updated.players.first?.id
        // `-walkoutPlace` picks where the winner is from, so each branch of
        // the walkout's map can be watched without a new fixture.
        if let winner = updated.players.firstIndex(where: { $0.id == updated.winnerId }) {
            HomeDebugMemberFixture.placeWalkoutWinner(
                &updated.players[winner], inJourney: eventID == HomeDebugMemberFixture.matchAwardEventID)
            // His card goes up, as the server does when it announces him
            // (record_match_award_boost). A winner nobody has rated gets none.
            if let base = MatchAwardPlayerStats.demoBase(for: updated.players[winner], isDemo: true) {
                let boost = MatchAwardBoost.award(baseOverall: base.overall)
                updated.winnerBoost = boost
                updated.players[winner].awardBoost = boost
                HomeDebugMemberFixture.recordMatchAwardBoost(boost, for: updated.players[winner].userId)
            }
        }
        updated.canCheer = true
        updated.cheers = Self.demoCheers(excluding: updated.winnerId)
        award = updated
    }

    /// `-demoCheerFails 2`: the first two cheers do not get through.
    private static var cheerFailuresLeft = UserDefaults.standard.integer(forKey: "demoCheerFails")

    private static func failDemoCheer() throws {
        guard cheerFailuresLeft > 0 else { return }
        cheerFailuresLeft -= 1
        throw URLError(.notConnectedToInternet)
    }

    static func demoCheers(excluding winnerID: UUID?, before end: Date = .now) -> [MatchAwardCheer] {
        // The page before anyone has said a word to him.
        if ProcessInfo.processInfo.arguments.contains("-demoNoCheers") { return [] }
        let lines: [(String, String?, String?)] = [
            ("خالد مسلمي", "🐐", "استاهلها والله"),
            ("عماد العسيري", "🔥", nil),
            ("عبدالرحمن الخزيم", "👏", "الهدف الثاني ما ينسى"),
            ("مازن الدوسري", "💪", nil),
            ("سلمان الحربي", "😂", "خلّ الحارس ينام الليلة"),
        ]
        return lines.enumerated().map { index, line in
            MatchAwardCheer(userId: HomeDebugMemberFixture.ownerPlayerID(at: 400 + index), name: line.0,
                            avatarURL: HomeDebugMemberFixture.DemoFaces.photo(at: index + 3),
                            emoji: line.1, note: line.2,
                            updatedAt: end.addingTimeInterval(Double(-60 * (index + 1))))
        }
    }
    #endif
}

extension Notification.Name {
    static let matchAwardDemoChanged = Notification.Name("matchAwardDemoChanged")
}
