#if DEBUG
import Foundation

/// Joining a group by the admin's approval, both sides of it, with no backend.
///
/// The admin's side lives on the padel group the tester owns: its policy is
/// «بموافقتي» and three people are waiting. The requester's side is three
/// invite codes that answer locally, one per thing an invite link can lead to.
/// Every code is 12 letters, so it also passes the deep-link check and can be
/// opened as `sirr://join/<code>`.
///
/// What the tester does (accepting, asking, withdrawing) is remembered for the
/// life of the launch in the statics below. They sit here rather than on
/// `HomeStore` for the reason `submittedRatings` does: fixture data, not app
/// state. The store's own dictionaries are what the views observe.
extension HomeDebugMemberFixture {
    // MARK: The admin's side

    /// The upcoming exercise the requests are tried from. Reuses the padel
    /// event id, like every other tryout reuses one.
    static func joinRequestsTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: padelEventID,
            title: "تجربة: طلبات الانضمام",
            startAt: joinTryoutEvening(daysAhead: 5, from: referenceDate),
            locationName: "نادي الواحة للبادل",
            capacity: 8,
            price: 0,
            isCancelled: false,
            artIndex: 1,
            isRecurring: false,
            templateId: nil,
            paymentMethodIds: [],
            publishedAt: referenceDate
        )
    }

    /// Three people waiting to be let into the padel group. They are players
    /// of the member-side groups, so once accepted their rows open a player
    /// sheet the fixture can already answer for.
    static let seededJoinRequests: [FeedJoinRequest] = joinRequests(fromRosterAt: [4, 6, 8])

    /// With `-demoJoinRequestArrives`, one more person asks a few seconds
    /// after the tester has answered everyone waiting, with the exercise page
    /// still open, so the dot can be watched coming back.
    static let showsJoinRequestArrival = ProcessInfo.processInfo.arguments.contains("-demoJoinRequestArrives")
    static let joinRequestArrivalDelay: Duration = .seconds(6)
    static let arrivingJoinRequest: FeedJoinRequest? = joinRequests(fromRosterAt: [2]).first
    /// Once per launch: reopening the page must not bring him back.
    static var playedJoinRequestArrival = false

    /// Whoever the tester let into the padel group. The installer rebuilds
    /// that group's member list on every workspace load; these are put back.
    static var admittedJoiners: [FeedTeamMember] = []

    private static func joinRequests(fromRosterAt indexes: [Int]) -> [FeedJoinRequest] {
        let players = roster()
        return indexes.compactMap { index in
            guard players.indices.contains(index) else { return nil }
            let player = players[index]
            return FeedJoinRequest(
                id: UUID(uuidString: String(format: "A9900000-0000-4000-8000-%012d", index))!,
                userId: player.userId ?? player.id,
                name: player.name,
                // A padel side, not the football line the roster seed carries.
                position: index.isMultiple(of: 4) ? "يمين" : "يسار"
            )
        }
    }

    /// 8:30 in the evening, after the other tryouts on the shelf.
    private static func joinTryoutEvening(daysAhead: Int, from date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .tamrin
        let day = calendar.date(byAdding: .day, value: daysAhead, to: date) ?? date
        return calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
    }

    // MARK: The requester's side

    /// A group that asks for approval: the preview says so, the button reads
    /// «اطلب الانضمام», and asking leads to the waiting state.
    static let approvalJoinCode = "DEMOAPPROVAL"
    /// An open group: joining adds it to Home at once.
    static let openJoinCode = "DEMOOPENJOIN"
    /// A group whose admin already said no, to see what that person reads.
    static let declinedJoinCode = "DEMODECLINED"

    static let approvalJoinTeamID = UUID(uuidString: "D3B00000-0000-4000-8000-00000A990001")!
    static let openJoinTeamID = UUID(uuidString: "D3B00000-0000-4000-8000-00000A990002")!
    static let declinedJoinTeamID = UUID(uuidString: "D3B00000-0000-4000-8000-00000A990003")!

    /// My request on the approval group, until I withdraw it.
    static var hasPendingJoinRequest = false
    static var hasJoinedOpenGroup = false

    static let openJoinTeam = FeedTeam(
        id: openJoinTeamID,
        name: "تجربة: مجموعة مفتوحة",
        symbol: "figure.soccer",
        color: .pink,
        avatarData: nil,
        memberCount: 12,
        inviteCode: "DEMO-OPEN"
    )

    static func isJoinCode(_ code: String) -> Bool {
        guard isEnabled else { return false }
        return [approvalJoinCode, openJoinCode, declinedJoinCode].contains(code.uppercased())
    }

    /// The invite preview for one of the codes above, nil for any other code.
    static func invitePreview(code: String) -> WorkspaceInvitePreview? {
        guard isEnabled else { return nil }
        switch code.uppercased() {
        case approvalJoinCode:
            return WorkspaceInvitePreview(
                id: approvalJoinTeamID,
                name: "تجربة: مجموعة بموافقة المشرف",
                ownerName: "مشرف التجربة",
                memberCount: 14,
                isMember: false,
                joinPolicy: GroupJoinPolicy.approval.rawValue,
                myRequestStatus: hasPendingJoinRequest ? MyJoinRequestStatus.pending.rawValue : nil
            )
        case openJoinCode:
            return WorkspaceInvitePreview(
                id: openJoinTeamID,
                name: openJoinTeam.name,
                ownerName: "مشرف التجربة",
                memberCount: hasJoinedOpenGroup ? openJoinTeam.memberCount : openJoinTeam.memberCount - 1,
                isMember: hasJoinedOpenGroup,
                joinPolicy: GroupJoinPolicy.open.rawValue
            )
        case declinedJoinCode:
            return WorkspaceInvitePreview(
                id: declinedJoinTeamID,
                name: "تجربة: طلب مرفوض",
                ownerName: "مشرف التجربة",
                memberCount: 9,
                isMember: false,
                joinPolicy: GroupJoinPolicy.approval.rawValue,
                myRequestStatus: MyJoinRequestStatus.declined.rawValue
            )
        default:
            return nil
        }
    }

    /// What join_workspace would answer for one of the codes above.
    static func join(code: String) -> JoinWorkspaceOutcome? {
        guard isEnabled else { return nil }
        switch code.uppercased() {
        case approvalJoinCode:
            hasPendingJoinRequest = true
            return .requested
        case openJoinCode:
            hasJoinedOpenGroup = true
            return .joined(openJoinTeamID)
        case declinedJoinCode:
            return .declined
        default:
            return nil
        }
    }

    /// True when the request belonged to the fixture and is gone now.
    static func withdrawJoinRequest(workspaceID: UUID) -> Bool {
        guard isEnabled, workspaceID == approvalJoinTeamID else { return false }
        hasPendingJoinRequest = false
        return true
    }

    /// Leaving the open group puts its code back to «انضمام», so joining can
    /// be tried again without a relaunch.
    static func forgetJoinedGroup(_ teamID: UUID) {
        if teamID == openJoinTeamID { hasJoinedOpenGroup = false }
    }
}
#endif
