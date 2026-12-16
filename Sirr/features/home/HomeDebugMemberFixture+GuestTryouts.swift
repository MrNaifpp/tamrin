#if DEBUG
import Foundation

/// Two more tryouts for the upcoming shelf, in the convention of
/// HomeDebugMemberFixture+FeatureTryouts.swift: one exercise per behaviour,
/// named for what it lets you try.
///
/// «تجربة: تسجيل بدون ضيوف» is the member's side of an exercise whose
/// organizer switched guests off. «تجربة: من سجّل الضيف» is the organizer's
/// side of a list where every way of being registered by someone else appears
/// at once.
extension HomeDebugMemberFixture {
    // MARK: Registering with guests off

    /// A group of its own, and minted ids, unlike the other tryouts. The
    /// guests switch belongs to the organizer and applies to his whole group;
    /// the tester does not run the member-side groups, so the only way he
    /// meets «guests off» is a group that arrives with it off. Putting the
    /// exercise in one of the existing member groups would also sit it beside
    /// one that allows guests, which a real group cannot hold.
    static let guestsOffTeamID = UUID(uuidString: "D3B00000-0000-4000-8000-000000000009")!
    static let guestsOffEventID = UUID(uuidString: "E3B00000-0000-4000-8000-000000000032")!

    static let guestsOffTeam = FeedTeam(
        id: guestsOffTeamID,
        name: "عضو: تسجيل بدون ضيوف",
        symbol: "figure.soccer",
        color: .pink,
        avatarData: nil,
        memberCount: 12,
        inviteCode: "DEMO-SOLO"
    )

    /// Free, open and half empty, so the sheet is the only thing between the
    /// tester and his seat: his own card with nothing to tick, and «تسجيل»
    /// awake from the start.
    static func guestsOffTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: guestsOffEventID,
            title: "تجربة: تسجيل بدون ضيوف",
            startAt: guestTryoutEvening(daysAhead: 5, from: referenceDate),
            locationName: "ملعب الياسمين",
            capacity: 14,
            price: 0,
            isCancelled: false,
            artIndex: 2,
            isRecurring: false,
            templateId: nil,
            paymentMethodIds: [],
            publishedAt: referenceDate,
            memberResponse: .invited,
            registrationSettings: RegistrationSettings(guestsAllowed: false)
        )
    }

    // MARK: Who registered the guest

    /// A member who registered a guest and has since left the group. He is in
    /// no member list, which is the point: the guest's row has to fall back
    /// to «ضيف» rather than pass for a member's own seat.
    private static let departedRegistrarID = UUID(uuidString: "F3B00000-0000-4000-8000-000000000097")!

    /// The organizer's own exercise, on the ids the group's upcoming exercise
    /// always had. Paid, because who registered a guest matters most where the
    /// organizer is asked whether that guest's share arrived. Exactly as many
    /// seats as people seated, so the two on the reserve list belong there.
    static func guestAttributionTryout(referenceDate: Date = .now) -> FeedOccurrence {
        let seated = guestAttributionRoster(referenceDate: referenceDate)
            .filter { $0.status != .waitlisted }
        return FeedOccurrence(
            id: ownerEventID,
            title: "تجربة: من سجّل الضيف",
            startAt: guestTryoutEvening(daysAhead: 6, from: referenceDate),
            locationName: "ملعب الرواد",
            capacity: seated.count,
            price: 45,
            isCancelled: false,
            artIndex: 1,
            isRecurring: false,
            templateId: ownerTemplateID,
            paymentMethodIds: paymentMethodIDs,
            publishedAt: referenceDate
        )
    }

    /// `ownerRoster()` already seats a guest whose share his member declared
    /// with his own, a guest registered without his member, a confirmed guest
    /// and a player the organizer typed in. These add what it lacks: a guest
    /// whose registrar cannot be named, and two guests on the reserve list
    /// (the first in line and one behind him, which read differently).
    static func guestAttributionRoster(referenceDate: Date = .now) -> [FeedMember] {
        var rows = ownerRoster(referenceDate: referenceDate)
        rows.append(
            FeedMember(
                id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000095")!,
                name: "أبو فهد العتيبي",
                status: .registered,
                addedBy: departedRegistrarID,
                joinedAt: referenceDate.addingTimeInterval(-7 * 60 * 60),
                // The one keeper on the list, so a split of this roster has one.
                position: "حارس"
            )
        )
        // The reserve list, oldest first: the order the roster RPC returns
        // and the order the page numbers them in. The server's queue holds
        // accounts only, so a real guest never waits on it; the local
        // registration path can queue one, and these two are where the
        // reserve row's line can be seen. No position: a guest has no
        // profile to carry one.
        rows.append(
            FeedMember(
                id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000096")!,
                name: "سعد الجهني",
                status: .waitlisted,
                addedBy: ownerPlayerID(at: 3),
                joinedAt: referenceDate.addingTimeInterval(-25 * 60)
            )
        )
        rows.append(
            FeedMember(
                id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000098")!,
                name: "ريان العسيري",
                status: .waitlisted,
                addedBy: ownerPlayerID(at: 5),
                joinedAt: referenceDate.addingTimeInterval(-15 * 60)
            )
        )
        return rows
    }

    /// 8:30 in the evening, `daysAhead` days from today: the same rule the
    /// other tryouts use (theirs is private to its file), so these two take
    /// the next places on the shelf after them.
    private static func guestTryoutEvening(daysAhead: Int, from date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .tamrin
        let day = calendar.date(byAdding: .day, value: daysAhead, to: date) ?? date
        return calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
    }
}
#endif
