#if DEBUG
import Foundation

/// «تجربة: الاحتياط والاعتذار»: a full exercise the tester holds no seat on.
///
/// Every other tryout either has room or already seats the tester, so the
/// reserve button never appeared in the fixture and neither reserve push could
/// be tried. It lives in the member group because someone else organizes that
/// one, which is who those pushes are addressed to.
extension HomeDebugMemberFixture {
    /// A new id, unlike the other tryouts: nothing was keyed on an exercise
    /// like this one, and the ids still unused belong to the registration
    /// scenarios (one of them has a photo pinned to it).
    static let reserveEventID = UUID(uuidString: "E3B00000-0000-4000-8000-000000000070")!

    static func reserveTryout(referenceDate: Date = .now) -> FeedOccurrence {
        FeedOccurrence(
            id: reserveEventID,
            title: "تجربة: الاحتياط والاعتذار",
            startAt: reserveEvening(from: referenceDate),
            locationName: "ملعب النخيل",
            // One seat per player on its roster, so it is exactly full
            // however long the shared seed grows.
            capacity: reserveTryoutRoster(referenceDate: referenceDate).count,
            price: 0,
            isCancelled: false,
            artIndex: 1,
            isRecurring: false,
            templateId: nil,
            paymentMethodIds: [],
            publishedAt: referenceDate,
            memberResponse: .invited
        )
    }

    /// The member group's own players, every one of them seated.
    static func reserveTryoutRoster(referenceDate: Date = .now) -> [FeedMember] {
        roster(referenceDate: referenceDate)
    }

    /// 8:30 in the evening a week out: a day of its own, after every tryout
    /// that came first.
    private static func reserveEvening(from date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .tamrin
        let day = calendar.date(byAdding: .day, value: 7, to: date) ?? date
        return calendar.date(bySettingHour: 20, minute: 30, second: 0, of: day) ?? day
    }
}
#endif
