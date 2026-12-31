#if DEBUG
import Foundation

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

    private var myPreviewName: String {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "حساب التجربة" : name
    }

    /// Call after a local registration settles. A reserve place tells the
    /// organizer; a seat tells him too, but that push is not one of the new ones.
    func previewReservePush(for occurrence: FeedOccurrence) {
        // In a group the tester runs he is the organizer, the one this push is
        // addressed to: his own place tells nobody.
        guard !isOwner(of: occurrence),
              myRegistration(for: occurrence)?.status == .waitlisted else { return }
        PushPreview.memberWaitlisted.show(
            eventID: occurrence.id,
            eventName: occurrence.title,
            actorName: myPreviewName
        )
    }

    /// Call once a local registration, guests and all, has settled. The tap
    /// that takes the last place tells everybody it is full, and tells whoever
    /// has a place that it is kept, the one who tapped included. In a group the
    /// tester runs he is the organizer, who hears of it another way.
    func previewFullPush(for occurrence: FeedOccurrence) {
        guard !isOwner(of: occurrence),
              let mine = myRegistration(for: occurrence), mine.status != .waitlisted,
              occurrence.capacity > 0,
              registeredCount(for: occurrence) >= occurrence.capacity else { return }
        PushPreview.eventFull.show(eventID: occurrence.id, eventName: occurrence.title, isSeated: true)
    }

    /// Call before a local withdrawal rewrites the roster: afterwards nothing
    /// says a reserve place was given up. Giving up a seat has no preview: it
    /// tells the organizer alone, with the push he always had. The organizer
    /// cannot decline his own exercise on the server at all.
    func previewWithdrawalPush(for occurrence: FeedOccurrence) {
        guard !isOwner(of: occurrence),
              myRegistration(for: occurrence)?.status == .waitlisted else { return }
        PushPreview.waitlistLeft.show(
            eventID: occurrence.id,
            eventName: occurrence.title,
            actorName: myPreviewName
        )
    }

    /// `-demoPush <kind>`: one preview a few seconds after the fixture is up,
    /// so the tap can also be tried from the lock screen or with the app
    /// closed. Reads the store rather than fixed ids for the group pushes, so
    /// it follows whatever exercise the fixture gives that group.
    func previewLaunchPushIfAsked() {
        guard let kind = PushPreview.takeLaunchRequest() else { return }
        let delay = PushPreview.launchDelay
        switch kind {
        case .memberWaitlisted, .waitlistLeft:
            // To the organizer about a teammate, on the full exercise.
            let event = occurrence(withID: HomeDebugMemberFixture.reserveEventID)
            kind.show(
                eventID: event?.id,
                eventName: event?.title ?? "",
                actorName: previewTeammateName(in: HomeDebugMemberFixture.teamID),
                after: delay
            )
        case .workspaceJoinRequested:
            // To the organizer of a group the tester runs, about whoever is
            // really waiting on it, so the banner and the list behind it agree.
            let groupID = HomeDebugMemberFixture.padelTeamID
            kind.show(
                eventID: nextExercise(in: groupID)?.id,
                workspaceID: groupID,
                actorName: joinRequests(for: groupID).first?.name
                    ?? previewTeammateName(in: HomeDebugMemberFixture.teamID),
                groupName: teams.first { $0.id == groupID }?.name,
                after: delay
            )
        case .workspaceJoinAccepted:
            // To the requester, about a group someone else runs.
            let groupID = HomeDebugMemberFixture.teamID
            kind.show(
                eventID: nextExercise(in: groupID)?.id,
                workspaceID: groupID,
                groupName: teams.first { $0.id == groupID }?.name,
                after: delay
            )
        case .eventInvited:
            // To the tester, about an exercise still waiting for him.
            let event = previewExercise(holdingAPlace: false)
            kind.show(eventID: event?.id, eventName: event?.title ?? "", after: delay)
        case .eventFull:
            // To the tester, about an exercise he has a place in.
            let event = previewExercise(holdingAPlace: true)
            kind.show(eventID: event?.id, eventName: event?.title ?? "", isSeated: true, after: delay)
        case .matchAwardNominated:
            // To me as one of the three. With `-demoNominee` the vote really
            // waits for me, so the tap leads into the flow.
            let mine = MatchAwardModel.scenarioModel.demoTodo()
            kind.show(
                eventID: HomeDebugMemberFixture.matchAwardEventID,
                eventName: MatchAwardModel.scenarioModel.award?.title ?? "",
                missing: mine.map { [.init(card: $0.needsCard, place: $0.needsPlace)] } ?? [],
                after: delay
            )
        case .matchAwardWaiting:
            // To me as the organizer. The award page's «…» menu sends it with
            // whoever is really missing.
            kind.show(
                eventID: HomeDebugMemberFixture.matchAwardEventID,
                eventName: MatchAwardModel.scenarioModel.award?.title ?? "",
                missing: [.init(name: "خالد مسلمي", card: true, place: false)],
                after: delay
            )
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

    /// Somebody in the group who is neither the tester nor its organizer.
    private func previewTeammateName(in teamID: UUID) -> String? {
        members(for: teamID).first { $0.role == .member && $0.id != currentUserID }?.displayName
    }
}
#endif
