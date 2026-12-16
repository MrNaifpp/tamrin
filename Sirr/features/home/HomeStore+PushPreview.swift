#if DEBUG
import Foundation

/// Which push a fixture action would have queued on the server, so the tester
/// watches it arrive: see `HomeDebugMemberFixture+PushPreview.swift`.
///
/// The fixture has one actor, so the tester receives what the organizer or the
/// rest of the group would. The conditions repeat, in the fixture's terms, the
/// ones in supabase/migrations/20261216110000_reserve_and_reopened_seat_pushes.sql
/// and, for the ratings pushes (launch argument only), 20261216120000_rating_pushes.sql;
/// those files decide who really hears what.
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

    /// Call before a local withdrawal rewrites the roster: afterwards nothing
    /// says whether a seat or a reserve place was given up, or how full the
    /// exercise was.
    func previewWithdrawalPush(for occurrence: FeedOccurrence) {
        // No seat and no reserve place is an invitation declined, which keeps
        // the push it always had. The organizer cannot decline his own
        // exercise on the server at all.
        guard !isOwner(of: occurrence),
              let mine = myRegistration(for: occurrence)?.status else { return }
        if mine == .waitlisted {
            PushPreview.waitlistLeft.show(
                eventID: occurrence.id,
                eventName: occurrence.title,
                actorName: myPreviewName
            )
            return
        }

        // «باقي مكان»: full while I still held my seat, and nobody waiting to
        // be moved into it. A locked or started exercise sends no one after it.
        let live = self.occurrence(withID: occurrence.id) ?? occurrence
        let wasFull = live.capacity > 0 && registeredCount(for: live) >= live.capacity
        guard wasFull,
              waitlistCount(for: live) == 0,
              !live.registrationLocked,
              live.startAt > .now else { return }
        PushPreview.seatReopened.show(eventID: live.id, eventName: live.title)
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
        case .seatReopened:
            let event = occurrence(withID: HomeDebugMemberFixture.paidMemberEventID)
            kind.show(eventID: event?.id, eventName: event?.title ?? "", after: delay)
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
        case .ratingMomentum:
            // To the group about a teammate three people just rated. On the
            // server the tap lands on the last exercise the player held a seat
            // in; here that is the rating tryout, whose roster has him on it.
            let groupID = HomeDebugMemberFixture.teamID
            let event = occurrence(withID: HomeDebugMemberFixture.eventID)
            let player = event.flatMap { exercise in
                roster(for: exercise).first { HomeDebugMemberFixture.isCardPlayer($0.id) }?.name
            }
            kind.show(
                eventID: event?.id,
                workspaceID: groupID,
                eventName: event?.title ?? "",
                actorName: player ?? previewTeammateName(in: groupID),
                groupName: teams.first { $0.id == groupID }?.name,
                after: delay
            )
        case .matchAwardRerate:
            // To the group about its man of the match, on the match itself.
            let event = occurrence(withID: HomeDebugMemberFixture.matchAwardEventID)
            kind.show(
                eventID: event?.id,
                eventName: event?.title ?? "",
                actorName: HomeDebugMemberFixture.matchAwardRoster().first?.name,
                after: delay
            )
        case .ratingReminder:
            // To the tester, about the group whose players he could rate.
            let groupID = HomeDebugMemberFixture.teamID
            let event = occurrence(withID: HomeDebugMemberFixture.eventID)
            kind.show(
                eventID: event?.id,
                workspaceID: groupID,
                eventName: event?.title ?? "",
                groupName: teams.first { $0.id == groupID }?.name,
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

    /// Somebody in the group who is neither the tester nor its organizer.
    private func previewTeammateName(in teamID: UUID) -> String? {
        members(for: teamID).first { $0.role == .member && $0.id != currentUserID }?.displayName
    }
}
#endif
