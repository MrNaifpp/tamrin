#if DEBUG
import UIKit

/// Which push a fixture action would have queued on the server, so the tester
/// watches it arrive: see `HomeDebugMemberFixture+PushPreview.swift`.
///
/// The fixture has one actor, so the tester receives what the organizer or the
/// rest of the group would. The conditions repeat, in the fixture's terms, the
/// ones in supabase/migrations/20261216110000_reserve_and_reopened_seat_pushes.sql,
/// less the three that 20261231120000_member_pushes_removed.sql took away, and
/// in 20261231140000_pushes_reach_who_they_concern.sql; those files decide who
/// really hears what.
extension HomeStore {
    private typealias PushPreview = HomeDebugMemberFixture.PushPreview

    /// Me, the way somebody else's phone shows me.
    private var myself: PersonNotification.Person {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = avatarData.flatMap { photo in
            HomeDebugMemberFixture.demoPicture("me-\(photo.count).jpg") { photo }
        }
        return .init(id: (currentUserID ?? HomeDebugMemberFixture.memberFallbackID).uuidString.lowercased(),
                     name: name.isEmpty ? "حساب التجربة" : name,
                     picture: avatarUrl.flatMap(URL.init) ?? kept)
    }

    /// Call after a local registration settles. A reserve place tells the
    /// organizer, in other words than a seat does (`previewSeatPush`).
    func previewReservePush(for occurrence: FeedOccurrence) {
        // In a group the tester runs he is the organizer, the one this push is
        // addressed to: his own place tells nobody.
        guard !isOwner(of: occurrence),
              myRegistration(for: occurrence)?.status == .waitlisted else { return }
        PushPreview.memberWaitlisted.show(eventID: occurrence.id, eventName: occurrence.title, person: myself)
    }

    /// Call when a local registration is left for the organizer to accept.
    func previewRequestPush(for occurrence: FeedOccurrence) {
        guard !isOwner(of: occurrence) else { return }
        PushPreview.registrationRequested.show(eventID: occurrence.id, eventName: occurrence.title, person: myself)
    }

    /// Call once a local registration, guests and all, has settled. A seat
    /// tells the organizer who took it. The tap that takes the last place
    /// tells everybody it is full, and tells whoever has a place that it is
    /// kept, the one who tapped included; of the two, he is shown that one. In
    /// a group the tester runs he is the organizer: nobody is told of his seat.
    func previewSeatPush(for occurrence: FeedOccurrence, guests: Int) {
        guard !isOwner(of: occurrence),
              let mine = myRegistration(for: occurrence), mine.status != .waitlisted else { return }
        if occurrence.capacity > 0, registeredCount(for: occurrence) >= occurrence.capacity {
            PushPreview.eventFull.show(eventID: occurrence.id, eventName: occurrence.title, isSeated: true)
        } else {
            PushPreview.memberRegistered.show(eventID: occurrence.id, eventName: occurrence.title,
                                              person: myself, guests: guests)
        }
    }

    /// Call before a local withdrawal rewrites the roster: afterwards nothing
    /// says what was given up, a seat or a reserve place. The organizer cannot
    /// decline his own exercise on the server at all.
    func previewWithdrawalPush(for occurrence: FeedOccurrence) {
        guard !isOwner(of: occurrence), let mine = myRegistration(for: occurrence) else { return }
        let kind: PushPreview = mine.status == .waitlisted ? .waitlistLeft : .memberDeclined
        kind.show(eventID: occurrence.id, eventName: occurrence.title, person: myself)
    }

    /// `-demoPush <kind>`: a preview a few seconds after the fixture is up, so
    /// the tap can also be tried from the lock screen or with the app closed.
    /// `-demoPush people` sends one every time the app is left instead.
    func previewLaunchPushIfAsked() {
        for (turn, kind) in PushPreview.takeLaunchRequest().enumerated() {
            preview(kind, turn: turn, after: PushPreview.launchDelay + Double(turn))
        }
        guard PushPreview.takeLeavingRequest() else { return }
        Task { [weak self] in
            var turn = 0
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification) {
                self?.preview(PushPreview.aboutPeople[turn % PushPreview.aboutPeople.count], turn: turn,
                              after: PushPreview.afterAction)
                turn += 1
            }
        }
    }

    /// Reads the store rather than fixed ids for the group pushes, so they
    /// follow whatever exercise the fixture gives that group.
    private func preview(_ kind: PushPreview, turn: Int, after delay: TimeInterval) {
        let mine = HomeDebugMemberFixture.ownerTeamID
        let someone = previewTeammate(turn)
        switch kind {
        case .memberWaitlisted, .waitlistLeft, .memberRegistered, .memberAddedGuests, .memberDeclined,
             .registrationRequested, .registrationAccepted, .addedToEvent, .registrationReacted:
            // The full exercise is the one with a reserve list, when it is there.
            let full = kind == .memberWaitlisted || kind == .waitlistLeft
                ? occurrence(withID: HomeDebugMemberFixture.reserveEventID) : nil
            let event = full ?? nextExercise(in: mine)
            kind.show(eventID: event?.id, eventName: event?.title ?? "", person: someone,
                      guests: kind == .memberAddedGuests ? 2 : 0,
                      substitute: previewTeammate(turn + 1)?.name, after: delay)
        case .paymentReminder, .paymentDeclared, .paymentPaid, .paymentConfirmed, .paymentRejected,
             .lineupThoughtReacted, .lineupThoughtReplied, .matchAwardCheered, .matchAwardNominated, .matchAwardWaiting:
            // About the exercise that was played. With `-demoNominee` the vote
            // really waits for me, so that tap leads into the flow.
            let todo = MatchAwardModel.scenarioModel.demoTodo()
            let missing: PushPreview.Missing? = switch kind {
            case .matchAwardWaiting: .init(name: someone?.name, card: true, place: false)
            case .matchAwardNominated: todo.map { .init(card: $0.needsCard, place: $0.needsPlace) }
            default: nil
            }
            kind.show(eventID: HomeDebugMemberFixture.matchAwardEventID,
                      eventName: MatchAwardModel.scenarioModel.award?.title ?? "",
                      person: someone, isOver: true, missing: missing.map { [$0] } ?? [], after: delay)
        case .workspaceJoinRequested:
            // About whoever is really waiting on me, so the banner and the
            // list behind it agree.
            let groupID = HomeDebugMemberFixture.padelTeamID
            let waiting = joinRequests(for: groupID).first
            kind.show(
                eventID: nextExercise(in: groupID)?.id, workspaceID: groupID,
                person: waiting.map { .init(id: $0.userId.uuidString.lowercased(), name: $0.name,
                                            picture: $0.avatarUrl.flatMap(URL.init)) } ?? someone,
                groupName: teams.first { $0.id == groupID }?.name, after: delay)
        case .memberJoinedWorkspace, .workspaceJoinAccepted:
            kind.show(eventID: nextExercise(in: mine)?.id, workspaceID: mine, person: someone,
                      groupName: teams.first { $0.id == mine }?.name, after: delay)
        case .eventInvited, .eventFull:
            // About an exercise still waiting for me, and one I have a place in.
            let event = previewExercise(holdingAPlace: kind == .eventFull)
            kind.show(eventID: event?.id, eventName: event?.title ?? "", isSeated: kind == .eventFull, after: delay)
        }
    }

    /// Where a group-join push lands: the group's nearest exercise still to
    /// come, as the join migration picks it. Nil opens Home.
    private func nextExercise(in teamID: UUID) -> FeedOccurrence? {
        scheduleOccurrences(for: teamID).first {
            $0.isPublished && !$0.isCancelled && !$0.isPast()
        }
    }

    /// The nearest exercise the tester has a place in, or has none in yet, in
    /// a group somebody else runs: an organizer hears neither push. The nearest
    /// of all when the fixture holds no such exercise, so the words always have
    /// a name to carry.
    private func previewExercise(holdingAPlace isSeated: Bool) -> FeedOccurrence? {
        let upcoming = teams
            .flatMap { scheduleOccurrences(for: $0.id) }
            .filter { $0.isPublished && !$0.isCancelled && !$0.isPast() }
            .sorted { $0.startAt < $1.startAt }
        return upcoming.first {
            let status = myRegistration(for: $0)?.status
            return !isOwner(of: $0)
                && (isSeated ? status != nil && status != .waitlisted : status == nil)
        } ?? upcoming.first
    }

    /// Somebody else in the group I run, another one each time: the three with
    /// a picture, then one without, who shows as the first letter of his name.
    private func previewTeammate(_ turn: Int) -> PersonNotification.Person? {
        let others = members(for: HomeDebugMemberFixture.ownerTeamID).filter { $0.role == .member }
        let faces = HomeDebugMemberFixture.cardPlayerNames
        let few = faces.compactMap { name in others.first { $0.displayName == name } }
            + others.filter { !faces.contains($0.displayName) }.prefix(1)
        guard !few.isEmpty else { return nil }
        let one = few[turn % few.count]
        return .init(id: one.id.uuidString.lowercased(), name: one.displayName, picture: one.avatarUrl.flatMap(URL.init))
    }
}
#endif
