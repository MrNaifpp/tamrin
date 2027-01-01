//
//  HomeStore+JoinRequests.swift
//  Sirr
//
//  Who may join a group, and the people waiting on its admin. A fixture or
//  preview group answers locally with the same shape the RPCs return, so both
//  sides can be tried without a backend.
//
//  The three dictionaries this reads are stored on HomeStore itself
//  (`joinPolicyByTeam`, `joinRequestsByTeam`, `pendingJoinCountByTeam`), keyed
//  by group rather than hung on FeedTeam: `teams` is rebuilt from the server
//  on every workspace load, and a field on the team would be wiped each time.
//

import Foundation

extension HomeStore {
    // MARK: Reading

    /// A group nobody has set, or a server from before the switch, is open.
    func joinPolicy(for teamID: UUID) -> GroupJoinPolicy {
        joinPolicyByTeam[teamID] ?? .open
    }

    /// The admin's list, oldest first. Empty for everyone else.
    func joinRequests(for teamID: UUID) -> [FeedJoinRequest] {
        guard isOwner(ofTeamID: teamID) else { return [] }
        return joinRequestsByTeam[teamID] ?? []
    }

    /// What the red dot asks. The list answers once it has been read; before
    /// that, the count that arrives with the group on launch and on every
    /// return to the foreground does, so the dot needs no request of its own.
    func hasPendingJoinRequests(for teamID: UUID) -> Bool {
        pendingJoinRequestCount(for: teamID) > 0
    }

    /// How many are waiting, for the places that say it in words: the card on
    /// Home and the banner on the exercise page. 0 for anyone but the admin.
    func pendingJoinRequestCount(for teamID: UUID) -> Int {
        guard isOwner(ofTeamID: teamID) else { return 0 }
        return max(joinRequestsByTeam[teamID]?.count ?? 0, pendingJoinCountByTeam[teamID] ?? 0)
    }

    /// The same question from an exercise page, which knows its exercise and
    /// not its group.
    func hasPendingJoinRequests(behind occurrence: FeedOccurrence) -> Bool {
        pendingJoinRequestCount(behind: occurrence) > 0
    }

    func pendingJoinRequestCount(behind occurrence: FeedOccurrence) -> Int {
        teamID(for: occurrence).map(pendingJoinRequestCount(for:)) ?? 0
    }

    // MARK: Loading

    /// Takes the policy and the waiting count off the workspace records. Both
    /// are nil on a server that predates the switch, and are left alone then.
    func applyJoinState(from records: [WorkspaceRecord]) {
        for record in records {
            if let policy = record.joinPolicy.flatMap(GroupJoinPolicy.init(rawValue:)),
               joinPolicyByTeam[record.id] != policy {
                joinPolicyByTeam[record.id] = policy
            }
            guard let count = record.pendingJoinRequests else { continue }
            if pendingJoinCountByTeam[record.id] != count {
                pendingJoinCountByTeam[record.id] = count
            }
            // A list read earlier that disagrees with the group's own count
            // is stale. Nobody waiting any more: keeping it would hold the
            // dot on after another device answered. Somebody new: the page
            // showing the list may be open right now, on a return to the
            // foreground, and must not wait to be opened again.
            guard let shown = joinRequestsByTeam[record.id], shown.count != count else { continue }
            if count == 0 {
                joinRequestsByTeam[record.id] = []
            } else {
                let teamID = record.id
                Task { await reloadJoinRequests(teamID) }
            }
        }
    }

    /// Admin only. A failure keeps what is showing: an empty list here would
    /// take the dot off requests that are still waiting.
    func reloadJoinRequests(_ teamID: UUID) async {
        guard isOwner(ofTeamID: teamID), !usesLocalGroupData(for: teamID) else { return }
        do {
            let waiting = try await WorkspaceService.shared.joinRequests(workspaceId: teamID)
            setJoinRequests(waiting, teamID: teamID)
        } catch {
            // The next open, push or return to the foreground tries again.
        }
    }

    /// The reload for places that run for every group and every open of a
    /// page: an open group with nobody waiting has no list worth a request.
    func reloadJoinRequestsIfExpected(_ teamID: UUID) async {
        guard joinPolicy(for: teamID) == .approval || hasPendingJoinRequests(for: teamID) else { return }
        await reloadJoinRequests(teamID)
    }

    /// Home is open when somebody asks: its cards say so then, not on the
    /// next launch.
    func reloadExpectedJoinRequests() async {
        for team in teams where isOwner(ofTeamID: team.id) {
            await reloadJoinRequestsIfExpected(team.id)
        }
    }

    // MARK: The admin's answer

    /// Nil on success, or what to tell the admin. The row leaves at once so
    /// the list moves under the finger; a refusal puts it back where it was.
    func respond(toJoin request: FeedJoinRequest, accept: Bool, teamID: UUID) async -> String? {
        guard isOwner(ofTeamID: teamID) else { return String(localized: "هذا الإجراء للمشرف فقط.") }
        let place = joinRequestsByTeam[teamID]?.firstIndex { $0.id == request.id }
        dropJoinRequest(request.id, teamID: teamID)

        if usesLocalGroupData(for: teamID) {
            if accept { admitLocally([request], teamID: teamID) }
            return nil
        }
        do {
            let answer = try await WorkspaceService.shared.respondJoinRequest(
                id: request.id,
                accept: accept
            )
            // A reload that landed while this was out may have brought the
            // row back from the server's older answer.
            dropJoinRequest(request.id, teamID: teamID)
            switch answer {
            case .accepted:
                // He is a member now: the list and its count have to say so.
                await loadGroupDetails(teamID)
            case .declined:
                break
            case .notFound:
                // Already answered on another device or withdrawn. Not an
                // error; read both lists again and say nothing.
                await loadGroupDetails(teamID)
            }
            return nil
        } catch {
            restoreJoinRequest(request, at: place, teamID: teamID)
            return ServerErrorMessage.arabic(for: error)
        }
    }

    /// Saves the group's switch. Returns the reason it failed, or nil. Going
    /// back to open lets in everyone who was waiting, here as on the server.
    func updateJoinPolicy(_ policy: GroupJoinPolicy, teamID: UUID) async -> String? {
        guard isOwner(ofTeamID: teamID) else { return String(localized: "هذا الإجراء للمشرف فقط.") }
        if usesLocalGroupData(for: teamID) {
            joinPolicyByTeam[teamID] = policy
            if policy == .open {
                admitLocally(joinRequestsByTeam[teamID] ?? [], teamID: teamID)
                setJoinRequests([], teamID: teamID)
            }
            return nil
        }
        do {
            let saved = try await WorkspaceService.shared.setJoinPolicy(workspaceId: teamID, policy: policy)
            joinPolicyByTeam[teamID] = saved.joinPolicy.flatMap(GroupJoinPolicy.init(rawValue:)) ?? policy
            if policy == .open {
                // The server admitted them in the same call. The member list
                // is read again when the details page next opens.
                setJoinRequests([], teamID: teamID)
            } else if let count = saved.pendingJoinRequests {
                pendingJoinCountByTeam[teamID] = count
            }
            return nil
        } catch {
            return ServerErrorMessage.arabic(for: error)
        }
    }

    // MARK: The requester

    /// Takes back my own request. Returns the reason it failed, or nil.
    func withdrawJoinRequest(workspaceID: UUID) async -> String? {
        do {
            try await WorkspaceService.shared.withdrawJoinRequest(workspaceId: workspaceID)
            return nil
        } catch {
            return ServerErrorMessage.arabic(for: error)
        }
    }

    /// Puts a group just joined by code on Home.
    func showJoinedTeam(_ teamID: UUID) async {
        #if DEBUG
        if teamID == HomeDebugMemberFixture.openJoinTeamID {
            installFixtureOpenJoinGroup()
            focusTeam(id: teamID)
            return
        }
        #endif
        await loadWorkspaces(preferred: teamID)
    }

    // MARK: Local state

    private func setJoinRequests(_ waiting: [FeedJoinRequest], teamID: UUID) {
        joinRequestsByTeam[teamID] = waiting
        pendingJoinCountByTeam[teamID] = waiting.count
    }

    private func dropJoinRequest(_ id: UUID, teamID: UUID) {
        guard let waiting = joinRequestsByTeam[teamID],
              waiting.contains(where: { $0.id == id }) else { return }
        setJoinRequests(waiting.filter { $0.id != id }, teamID: teamID)
    }

    private func restoreJoinRequest(_ request: FeedJoinRequest, at place: Int?, teamID: UUID) {
        var waiting = joinRequestsByTeam[teamID] ?? []
        guard !waiting.contains(where: { $0.id == request.id }) else { return }
        waiting.insert(request, at: min(place ?? waiting.count, waiting.count))
        setJoinRequests(waiting, teamID: teamID)
    }

    /// The path with no server: an accepted person simply joins the member
    /// list, as a member and nothing more. He registers himself.
    private func admitLocally(_ requests: [FeedJoinRequest], teamID: UUID) {
        var members = membersByTeam[teamID] ?? []
        for request in requests where !members.contains(where: { $0.id == request.userId }) {
            let member = FeedTeamMember(
                id: request.userId,
                displayName: request.name,
                role: .member,
                isPending: false,
                avatarUrl: request.avatarUrl,
                position: request.position
            )
            members.append(member)
            #if DEBUG
            if teamID == HomeDebugMemberFixture.padelTeamID {
                HomeDebugMemberFixture.admittedJoiners.append(member)
            }
            #endif
        }
        membersByTeam[teamID] = members
    }
}

#if DEBUG
extension HomeStore {
    /// The fixture's join scenarios. The installer that calls this reruns on
    /// every workspace load, so the requests are seeded only the first time:
    /// ones the tester already answered must not come back.
    func installJoinRequestsFixture() {
        let padel = HomeDebugMemberFixture.padelTeamID
        if joinPolicyByTeam[padel] == nil {
            joinPolicyByTeam[padel] = .approval
            setJoinRequests(HomeDebugMemberFixture.seededJoinRequests, teamID: padel)
        }

        // The installer has just rebuilt this group's members from its seed.
        var members = membersByTeam[padel] ?? []
        let admitted = HomeDebugMemberFixture.admittedJoiners.filter { joiner in
            !members.contains { $0.id == joiner.id }
        }
        if !admitted.isEmpty {
            members.append(contentsOf: admitted)
            membersByTeam[padel] = members
        }

        if HomeDebugMemberFixture.hasJoinedOpenGroup {
            installFixtureOpenJoinGroup()
        }
    }

    /// What `DEMOOPENJOIN` leads to: a member-side group with no session yet.
    func installFixtureOpenJoinGroup() {
        installFixtureJoinedGroup(
            HomeDebugMemberFixture.openJoinTeam,
            ownerID: HomeDebugMemberFixture.organizerID,
            members: HomeDebugMemberFixture.memberTeamMembers(
                currentUserID: currentUserID,
                profileName: profileName
            )
        )
    }

    /// `-demoJoinRequestArrives`: one more person asks while the admin is on
    /// the exercise page, so the dot and the row can be watched arriving. The
    /// real thing needs a push, which nothing local can send.
    ///
    /// He asks only once nobody is waiting: with the three seeded requests
    /// still there the dot is already on, and its arrival would show nothing.
    /// So the tester answers those three, and a few seconds later the dot
    /// comes back, on the button and in the open list alike.
    func playJoinRequestArrivalIfAsked(teamID: UUID) async {
        guard HomeDebugMemberFixture.showsJoinRequestArrival,
              teamID == HomeDebugMemberFixture.padelTeamID,
              !HomeDebugMemberFixture.playedJoinRequestArrival,
              let newcomer = HomeDebugMemberFixture.arrivingJoinRequest else { return }
        do {
            while joinPolicy(for: teamID) != .approval || !joinRequests(for: teamID).isEmpty {
                try await Task.sleep(for: .seconds(1))
            }
            try await Task.sleep(for: HomeDebugMemberFixture.joinRequestArrivalDelay)
        } catch {
            // The page closed first. Play it the next time it opens.
            return
        }
        var waiting = joinRequestsByTeam[teamID] ?? []
        // Once per launch, and once only when two pages were waiting for it.
        guard !HomeDebugMemberFixture.playedJoinRequestArrival,
              joinPolicy(for: teamID) == .approval,
              !waiting.contains(where: { $0.id == newcomer.id }) else { return }
        HomeDebugMemberFixture.playedJoinRequestArrival = true
        waiting.append(newcomer)
        setJoinRequests(waiting, teamID: teamID)
    }
}
#endif
