#if DEBUG
import Foundation

/// The server's half of a vote that waits for its nominees, played on the
/// phone. The rules are the ones in
/// `supabase/migrations/20261231130000_match_award_waits_for_nominees.sql`:
/// a quarter of an hour for the nominee, then the organizer is told, then five
/// more minutes, and then the vote goes out whoever is missing.
///
/// Nobody has to sit through the twenty minutes. The award page's «…» menu
/// moves the clock, and `-demoNominee` opens the app as one of the three (see
/// `demoPrepareNominee`).
extension MatchAwardModel {
    private static let namedAtKey = "demo.matchAward.namedAt"

    /// When the three were named. Nil before that.
    var demoNamedAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.namedAtKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.namedAtKey) }
    }

    private var demoDeadline: Date? { demoNamedAt?.addingTimeInterval(15 * 60) }
    private var demoOpensAt: Date? { demoNamedAt?.addingTimeInterval(20 * 60) }

    // MARK: What the server does

    func demoNominate(_ ids: [UUID]) {
        guard var updated = award else { return }
        updated.players = ids.compactMap { id in updated.players.first { $0.id == id } }
        // What I am missing is read now and not when the list was made: I may
        // have made my card since.
        if let me = updated.players.firstIndex(where: { $0.id == HomeDebugMemberFixture.matchAwardSelfID }) {
            let missing = HomeDebugMemberFixture.matchAwardSelfMissing
            updated.players[me].needsCard = missing.card
            updated.players[me].needsPlace = missing.place
        }
        updated.canNominate = false
        demoNamedAt = .now
        demoSettle(updated)
    }

    /// Opens the vote if nobody is missing anything, or keeps it waiting.
    private func demoSettle(_ next: MatchAward, anyway: Bool = false) {
        var next = next
        if anyway || !next.players.contains(where: \.isMissingSomething) {
            next.status = .open
            next.waiting = nil
            next.isNominated = nil
            next.todo = nil
            next.canVote = true
            next.closesAt = Date.now.addingTimeInterval(3600)
            next.votedCount = 0
            next.voterCount = 16
        } else if let deadline = demoDeadline, let opensAt = demoOpensAt {
            // A nominee is not told who else is missing, nor until when.
            next.waiting = demoIsNomineeOnly ? nil : .init(deadline: deadline, opensAt: opensAt)
            let me = next.players.first { $0.id == HomeDebugMemberFixture.matchAwardSelfID }
            next.isNominated = me != nil
            next.todo = me.flatMap { me in
                me.isMissingSomething ? .init(needsCard: me.needsCard == true, needsPlace: me.needsPlace == true) : nil
            }
        }
        award = next
    }

    /// The minute job: nothing waits past its twenty minutes. Before that it
    /// is worked out again all the same, since the app may have been opened
    /// as somebody else since.
    func demoTick() {
        guard let award, award.status == .nomination, !award.canNominate, let opensAt = demoOpensAt else { return }
        demoSettle(award, anyway: .now >= opensAt)
    }

    /// `my_match_award_todo`.
    func demoTodo() -> MatchAwardTodo? {
        demoTick()
        guard let award, !award.canNominate, award.status == .nomination || award.status == .open,
              let deadline = demoDeadline, let opensAt = demoOpensAt,
              let me = award.players.first(where: { $0.id == HomeDebugMemberFixture.matchAwardSelfID }),
              me.isMissingSomething else { return nil }
        return MatchAwardTodo(eventId: award.eventId, title: award.title,
                              needsCard: me.needsCard == true, needsPlace: me.needsPlace == true,
                              deadline: deadline, opensAt: opensAt, isOpen: award.status == .open)
    }

    /// `users_match_award_nominee_saved`: my card or my place reached the server.
    func demoSaved(card: Bool = false, place: Hometown? = nil) {
        guard var updated = award,
              let me = updated.players.firstIndex(where: { $0.id == HomeDebugMemberFixture.matchAwardSelfID }) else { return }
        if card { updated.players[me].needsCard = false }
        if let place {
            updated.players[me].needsPlace = false
            updated.players[me].hometown = place
        }
        if updated.status == .nomination, !updated.canNominate { demoSettle(updated) } else { award = updated }
    }

    // MARK: Moving it on by hand

    var demoIsWaiting: Bool { award?.status == .nomination && award?.canNominate == false }

    func demoOthersFinish() {
        guard var updated = award, demoIsWaiting else { return }
        for index in updated.players.indices where updated.players[index].id != HomeDebugMemberFixture.matchAwardSelfID {
            updated.players[index].needsCard = false
            updated.players[index].needsPlace = false
            if updated.players[index].hometown == nil {
                updated.players[index].hometown = HomeDebugMemberFixture.demoHometowns[index % HomeDebugMemberFixture.demoHometowns.count]
            }
        }
        demoSettle(updated)
    }

    /// The quarter of an hour is up: the organizer hears who has not finished.
    func demoQuarterPasses() {
        guard let award, demoIsWaiting else { return }
        demoNamedAt = Date.now.addingTimeInterval(-15 * 60)
        let missing = award.players.filter { $0.isMissingSomething && $0.id != HomeDebugMemberFixture.matchAwardSelfID }
        HomeDebugMemberFixture.PushPreview.matchAwardWaiting.show(
            eventID: award.eventId, eventName: award.title,
            person: missing.first.map { .init(id: $0.id.uuidString.lowercased(), name: $0.name, picture: $0.avatarURL.flatMap(URL.init)) },
            missing: missing.map { .init(name: $0.name, card: $0.needsCard == true, place: $0.needsPlace == true) },
            isMissingMyself: award.todo != nil)
        demoSettle(award)
    }

    /// And so are the five minutes after it.
    func demoLastCallPasses() {
        guard let award, demoIsWaiting else { return }
        demoNamedAt = Date.now.addingTimeInterval(-20 * 60)
        demoSettle(award, anyway: true)
    }

    // MARK: As one of the three

    /// True when the demo opened as a plain nominee and not as the organizer.
    var demoIsNomineeOnly: Bool { Self.nomineeRequest != nil }

    private static let nomineeRequest = UserDefaults.standard.string(forKey: "demoNominee")

    /// `-demoNominee both` (or `card`, `place`) opens the app as a nominee who
    /// is missing that. `late` is one the vote went out without; `others` is
    /// one who is not the last to finish; `kept` is one whose card and place
    /// are on this phone and never reached the server.
    ///
    /// It starts me over, my card, my tries and my place included, so the flow
    /// can be walked again. The card and the tries are the demo user's own;
    /// an account signed in on this phone keeps its.
    func demoPrepareNominee() {
        guard let request = Self.nomineeRequest, !HomeDebugMemberFixture.nomineePrepared else { return }
        HomeDebugMemberFixture.nomineePrepared = true
        if request != "kept" {
            if request != "place" { HomeDebugMemberFixture.eraseMyCard() }
            if request != "card" { HomeDebugMemberFixture.forgetMyPlace() }
        }
        resetScenario()
        guard var updated = award,
              let me = updated.players.first(where: { $0.id == HomeDebugMemberFixture.matchAwardSelfID }) else { return }
        var three = [updated.players[0], me, updated.players[request == "others" ? 3 : 1]]
        three[1].needsCard = request != "place"
        three[1].needsPlace = request != "card"
        updated.players = three
        updated.canNominate = false
        demoNamedAt = request == "late" ? Date.now.addingTimeInterval(-21 * 60) : .now
        demoSettle(updated, anyway: request == "late")
    }
}

extension HomeDebugMemberFixture {
    nonisolated(unsafe) static var nomineePrepared = false

    /// What my own profile lacks on this phone.
    @MainActor
    static var matchAwardSelfMissing: (card: Bool, place: Bool) {
        (PlayerCardLibrary.shared.portrait(for: matchAwardSelf.id) == nil, HomeStore.cachedHometown == nil)
    }

    /// As if I had never made a card: no portraits, and all three tries back.
    @MainActor
    static func eraseMyCard() {
        PlayerPortraitDemoService.shared.startOver()
    }

    /// The place on this phone. An open store has its own copy besides:
    /// `MatchAwardNominee.demoForgetMyPlace`.
    static func forgetMyPlace() { HomeStore.cachedHometown = nil }
}
#endif
