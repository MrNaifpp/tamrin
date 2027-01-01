#if DEBUG
import Foundation
import UserNotifications
import os

private let previewLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Sirr", category: "PushPreview")

/// The newer pushes, shown on the device as local notifications.
///
/// The fixture answers every tap locally, so nothing ever reaches
/// `push_outbox` and the wording of a push could not be seen, or its tap
/// tried, without a deployed backend and a paid-team build. A local
/// notification needs neither: it arrives through the same delegate
/// (`PushAppDelegate`), wears the same banner and carries the same `event_id`,
/// so tapping it runs the production route into the exercise.
///
/// `HomeStore+PushPreview.swift` decides which of these a fixture action
/// would have caused.
extension HomeDebugMemberFixture {
    /// Whether an id was minted by the fixture, which every one of its
    /// exercises is under this prefix. Asked before any store exists: a tap on
    /// a preview while signed out must reach Home, not the public event sheet,
    /// which would ask the server about an exercise only this device has.
    static func isLocalEventID(_ id: UUID) -> Bool {
        isEnabled && id.uuidString.hasPrefix("E3B00000-0000-4000-8000-")
    }

    /// The raw value is the kind as `push_outbox.type` spells it, which is
    /// also what `-demoPush <kind>` takes.
    enum PushPreview: String, CaseIterable {
        // About a person: his name is the title and his picture the icon, and
        // the words are what he did.
        case memberRegistered = "member_registered"
        case memberAddedGuests = "member_added_guests"
        case memberDeclined = "member_declined"
        case memberWaitlisted = "member_waitlisted"
        case waitlistLeft = "waitlist_left"
        case registrationRequested = "registration_requested"
        case registrationAccepted = "registration_accepted"
        case addedToEvent = "added_to_event"
        case memberJoinedWorkspace = "member_joined_workspace"
        case workspaceJoinRequested = "workspace_join_requested"
        case workspaceJoinAccepted = "workspace_join_accepted"
        case paymentReminder = "payment_reminder"
        case paymentDeclared = "payment_declared"
        case paymentPaid = "payment_paid"
        case paymentConfirmed = "payment_confirmed"
        case paymentRejected = "payment_rejected"
        case registrationReacted = "registration_reacted"
        case lineupThoughtReacted = "lineup_thought_reacted"
        case lineupThoughtReplied = "lineup_thought_replied"
        case matchAwardNominated = "match_award_nominated"
        case matchAwardWaiting = "match_award_waiting"
        case matchAwardCheered = "match_award_cheered"
        // The app's own.
        case eventInvited = "event_invited"
        case eventFull = "event_full"

        static let aboutPeople = allCases.filter { $0 != .eventInvited && $0 != .eventFull }

        /// Someone a vote is waiting for, as `push_outbox.details` lists him.
        struct Missing { var name: String?; var card: Bool; var place: Bool }

        /// A COPY of supabase/functions/send-push/copy.ts, which stays the only
        /// place push wording lives. Change the text there first, then here,
        /// then in copy_test.ts.
        ///
        /// Plain literals on purpose: a push is sent in Arabic whatever the
        /// phone's language, so none of this belongs in the string catalog.
        func wording(
            eventName: String,
            personName: String? = nil,
            groupName: String? = nil,
            guests: Int = 0,
            substitute: String? = nil,
            isSeated: Bool = false,
            isOver: Bool = false,
            missing: [Missing] = [],
            isMissingMyself: Bool = false
        ) -> (title: String, body: String) {
            let group = Self.name(groupName)
            let body: String
            switch self {
            case .memberRegistered:
                body = "سجّل \(guests > 0 ? "ومعه \(Self.guestPhrase(guests)) " : "")في \(eventName) ⚽"
            case .memberAddedGuests:
                body = "سجّل \(Self.guestPhrase(max(guests, 1))) في \(eventName) ⚽"
            case .memberDeclined:
                body = "اعتذر عن \(eventName) 🏳️" + (Self.name(substitute).map { " ودخل مكانه \($0) من الاحتياط." } ?? "")
            case .memberWaitlisted:
                body = "سجّل احتياط في \(eventName) 🕒"
            case .waitlistLeft:
                body = "اعتذر عن \(eventName)، وكان في الاحتياط."
            case .registrationRequested:
                body = "يبغى يسجّل في \(eventName) 🙋 ادخل ورد عليه."
            case .registrationAccepted:
                body = "وافق على تسجيلك في \(eventName) ✅ نشوفك في الملعب 🏃‍♂️"
            case .addedToEvent:
                body = "أضافك إلى «\(eventName)» ⚽ سجّل مكانك 👍"
            case .memberJoinedWorkspace:
                body = "انضم إلى \(group ?? "مجموعتك") 👋"
            case .workspaceJoinRequested:
                body = "يبغى ينضم \(group.map { "لـ \($0)" } ?? "لمجموعتك") 🙋 ادخل ورد عليه."
            case .workspaceJoinAccepted:
                body = "وافق على انضمامك \(group.map { "لـ \($0)" } ?? "للمجموعة") 🎉 سجّل في التمرين الجاي."
            case .paymentReminder:
                body = "يذكّرك بقطة \(eventName) 💸 \(isOver ? "افتح الموعد وسدّدها" : "سدّدها قبل الموعد") 🙏"
            case .paymentDeclared:
                body = "يقول إنه حوّل قطة \(eventName) 💸 راجعها وأكّدها 👍"
            case .paymentPaid:
                body = "دفع قطة \(eventName) بالبطاقة 💳 وتأكد مقعده تلقائيًا."
            case .paymentConfirmed:
                body = "أكّد قطتك لـ \(eventName) 💵 وأمورك طيبة"
            case .paymentRejected:
                body = "ما استلم قطتك لـ \(eventName). مكانك محفوظ، افتح التمرين لدفع القطة مجددًا."
            case .registrationReacted:
                body = "تفاعل مع تسجيلك في \(eventName) 👏"
            case .lineupThoughtReacted:
                body = "تفاعل مع خاطرتك في تشكيلة \(eventName) 🔥"
            case .lineupThoughtReplied:
                body = "رد على خاطرتك في تشكيلة \(eventName) 💬"
            case .matchAwardCheered:
                body = "يهنّيك على رجل المباراة في \(eventName) 👏"
            case .matchAwardNominated:
                let mine = missing.first
                let todo = switch (mine?.card ?? true, mine?.place ?? true) {
                case (true, false): "ادخل وسوّ بطاقتك"
                case (false, true): "ادخل وحدّد منطقتك"
                default: "ادخل وعبّ الناقص: بطاقتك ومنطقتك"
                }
                body = "رشّحك لرجل المباراة في \(eventName) 🏆 \(todo). معك ربع ساعة قبل ما ينزل التصويت."
            case .matchAwardWaiting:
                guard missing.count == 1, !isMissingMyself, let one = missing.first else {
                    return Self.waiting(eventName, missing, isMissingMyself)
                }
                let left = one.card && !one.place ? "باقي بطاقته"
                    : one.place && !one.card ? "باقي منطقته" : "باقي بطاقته ومنطقته"
                body = "ما كمّل بياناته ⏳ \(left). كلّمه الآن، تصويت \(eventName) ينزل بعد ٥ دقائق حتى لو ما كمّل."
            case .eventInvited:
                return ("نزل التمرين \"\(eventName)\" ⚽", "الحق وسجّل.")
            case .eventFull:
                return ("اكتمل العدد 🎉", isSeated
                    ? "مكانك محفوظ في \(eventName). نشوفك في الملعب 🏃‍♂️"
                    : "امتلأت مقاعد \(eventName)")
            }
            // The server has other words for a push whose person it cannot
            // name. Here everybody has one.
            return (Self.name(personName) ?? "لاعب", body)
        }

        /// `waitingCopy` in copy.ts: nobody in particular is missing.
        private static func waiting(_ eventName: String, _ missing: [Missing],
                                    _ myself: Bool) -> (title: String, body: String) {
            let names = missing.map { name($0.name) ?? "لاعب" }.joined(separator: " و")
            guard myself else {
                return ("مرشّحين ما كمّلوا بياناتهم ⏳",
                        "\(names.isEmpty ? "بعض المرشّحين" : names) ما كمّلوا. كلّمهم الآن، تصويت \(eventName) ينزل بعد ٥ دقائق حتى لو ما كمّلوا.")
            }
            return missing.isEmpty
                ? ("باقي بياناتك أنت ⏳",
                   "أنت من مرشّحي \(eventName) وما كمّلت. ادخل وعبّ الناقص، التصويت ينزل بعد ٥ دقائق.")
                : ("أنت وغيرك ما كمّلتوا بياناتكم ⏳",
                   "ما كمّلت بياناتك، ولا \(names). كمّلها وكلّم الباقي، تصويت \(eventName) ينزل بعد ٥ دقائق.")
        }

        /// `guestPhrase` in copy.ts.
        private static func guestPhrase(_ count: Int) -> String {
            switch count {
            case 1: "ضيف"
            case 2: "ضيفين"
            default: "\(count.formatted(.number.locale(Locale(identifier: "ar@numbers=arab")))) \(count <= 10 ? "ضيوف" : "ضيف")"
            }
        }

        /// Blank counts as missing, as `?.trim() ||` does in copy.ts.
        private static func name(_ raw: String?) -> String? {
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }

        /// Long enough for the sheet that caused it to finish closing, so the
        /// banner is read as the consequence of the tap.
        static let afterAction: TimeInterval = 2
        /// Long enough to leave the app, or close it, before it lands.
        static let afterLaunch: TimeInterval = 8

        /// Delivers this push as a local notification after `delay` seconds.
        ///
        /// `eventID` is the exercise a tap opens. Without one the tap only
        /// opens the app, which is what a group-join push does when the group
        /// has no upcoming exercise. `workspaceID` is the group such a push is
        /// about; the pushes about an exercise send none.
        func show(
            eventID: UUID?,
            workspaceID: UUID? = nil,
            eventName: String = "",
            person: PersonNotification.Person? = nil,
            groupName: String? = nil,
            guests: Int = 0,
            substitute: String? = nil,
            isSeated: Bool = false,
            isOver: Bool = false,
            missing: [Missing] = [],
            isMissingMyself: Bool = false,
            after delay: TimeInterval = PushPreview.afterAction
        ) {
            guard HomeDebugMemberFixture.isEnabled, !PushPreview.isXcodePreview else { return }
            let text = wording(eventName: eventName, personName: person?.name, groupName: groupName,
                               guests: guests, substitute: substitute,
                               isSeated: isSeated, isOver: isOver,
                               missing: missing, isMissingMyself: isMissingMyself)
            let kind = rawValue
            Task {
                let center = UNUserNotificationCenter.current()
                do {
                    // Asked here rather than through PushManager: the local
                    // build compiles that request out (TAMRIN_PERSONAL_TEAM has
                    // no push entitlement), and a local notification needs
                    // only the permission, not APNs.
                    guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                        previewLogger.notice("push preview \(kind, privacy: .public) skipped: notifications are not allowed for this build")
                        return
                    }
                    let content = UNMutableNotificationContent()
                    content.title = text.title
                    content.body = text.body
                    content.sound = .default
                    // Only what send-push puts beside `aps` (apnsPayload in
                    // apns.ts), so the tap and the picture go the production
                    // route and nothing here can flatter them. Lowercased, as
                    // Postgres prints a uuid.
                    var info: [String: Any] = [:]
                    if let eventID { info["event_id"] = eventID.uuidString.lowercased() }
                    if let workspaceID { info["workspace_id"] = workspaceID.uuidString.lowercased() }
                    if let person, person.name == text.title {
                        let picture = await HomeDebugMemberFixture.cardPlayerPhoto(named: person.name) ?? person.picture
                        info["person"] = ["id": person.id, "name": person.name,
                                          "picture": picture?.absoluteString].compactMapValues { $0 }
                    }
                    content.userInfo = info
                    try await center.add(UNNotificationRequest(
                        identifier: "tamrin.push-preview.\(kind).\(UUID().uuidString)",
                        // What TamrinNotificationService does to a real one: a
                        // local notification never passes through it.
                        content: await PersonNotification.dressed(content),
                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
                    ))
                } catch {
                    previewLogger.error("push preview \(kind, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }

        // MARK: Launch arguments

        private static let launchRequest = UserDefaults.standard.string(forKey: "demoPush")
        private static var launchRequestTaken = false
        private static var leavingRequestTaken = false

        /// `-demoPush <kind>`, or several with commas between them, once per
        /// launch however often the fixture is reinstalled. Empty when the
        /// argument is absent.
        static func takeLaunchRequest() -> [PushPreview] {
            guard !launchRequestTaken else { return [] }
            launchRequestTaken = true
            guard let raw = launchRequest, raw != "people" else { return [] }
            return raw.split(separator: ",").compactMap { asked in
                if let kind = PushPreview(rawValue: String(asked)) { return kind }
                let known = allCases.map(\.rawValue).joined(separator: ", ")
                previewLogger.error("-demoPush \(asked, privacy: .public) is not a push kind. Known: \(known, privacy: .public)")
                return nil
            }
        }

        /// `-demoPush people`: every time the app is left, the next push about
        /// somebody arrives, so they are seen where they are really seen. True
        /// once per launch as well.
        static func takeLeavingRequest() -> Bool {
            defer { leavingRequestTaken = true }
            return !leavingRequestTaken && launchRequest == "people"
        }

        /// `-demoPushDelay <seconds>` moves a launch preview earlier or later.
        static var launchDelay: TimeInterval {
            let asked = UserDefaults.standard.double(forKey: "demoPushDelay")
            return asked > 0 ? asked : afterLaunch
        }

        /// A canvas preview builds the same fixture, and must not ask for
        /// notification permission or schedule anything.
        private static var isXcodePreview: Bool {
            ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        }
    }
}
#endif
