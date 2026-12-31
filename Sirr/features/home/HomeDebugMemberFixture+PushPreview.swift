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
        case memberWaitlisted = "member_waitlisted"
        case waitlistLeft = "waitlist_left"
        case workspaceJoinRequested = "workspace_join_requested"
        case workspaceJoinAccepted = "workspace_join_accepted"
        case eventInvited = "event_invited"
        case eventFull = "event_full"
        case matchAwardNominated = "match_award_nominated"
        case matchAwardWaiting = "match_award_waiting"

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
            actorName: String? = nil,
            groupName: String? = nil,
            isSeated: Bool = false,
            missing: [Missing] = [],
            isMissingMyself: Bool = false
        ) -> (title: String, body: String) {
            let player = Self.name(actorName) ?? "لاعب"
            switch self {
            case .memberWaitlisted:
                return ("احتياط جديد 🕒", "\(player) سجّل احتياط في \(eventName)")
            case .waitlistLeft:
                return ("اعتذار من الاحتياط", "\(player) اعتذر عن \(eventName)، وكان في الاحتياط.")
            case .workspaceJoinRequested:
                let who = Self.name(actorName) ?? "لاعب جديد"
                let group = Self.name(groupName).map { "لـ \($0)" } ?? "لمجموعتك"
                return ("طلب انضمام 🙋", "\(who) يبغى ينضم \(group). ادخل ورد عليه.")
            case .workspaceJoinAccepted:
                let group = Self.name(groupName) ?? "المجموعة"
                return ("حيّاك معنا 🎉", "قُبل طلبك في \(group). سجّل في التمرين الجاي.")
            case .eventInvited:
                return ("نزل التمرين \"\(eventName)\" ⚽", "الحق وسجّل.")
            case .eventFull:
                return ("اكتمل العدد 🎉", isSeated
                    ? "مكانك محفوظ في \(eventName). نشوفك في الملعب 🏃‍♂️"
                    : "امتلأت مقاعد \(eventName)")
            case .matchAwardNominated:
                let mine = missing.first
                let todo = switch (mine?.card ?? true, mine?.place ?? true) {
                case (true, false): "ادخل وسوّ بطاقتك"
                case (false, true): "ادخل وحدّد منطقتك"
                default: "ادخل وعبّ الناقص: بطاقتك ومنطقتك"
                }
                return ("أنت مرشّح لرجل المباراة 🏆",
                        "رشّحك المشرف في \(eventName). \(todo). معك ربع ساعة قبل ما ينزل التصويت.")
            case .matchAwardWaiting:
                return Self.waiting(eventName, missing, isMissingMyself)
            }
        }

        /// `waitingCopy` in copy.ts.
        private static func waiting(_ eventName: String, _ missing: [Missing],
                                    _ myself: Bool) -> (title: String, body: String) {
            let names = missing.map { name($0.name) ?? "لاعب" }.joined(separator: " و")
            if myself {
                return missing.isEmpty
                    ? ("باقي بياناتك أنت ⏳",
                       "أنت من مرشّحي \(eventName) وما كمّلت. ادخل وعبّ الناقص، التصويت ينزل بعد ٥ دقائق.")
                    : ("أنت وغيرك ما كمّلتوا بياناتكم ⏳",
                       "ما كمّلت بياناتك، ولا \(names). كمّلها وكلّم الباقي، تصويت \(eventName) ينزل بعد ٥ دقائق.")
            }
            guard missing.count == 1, let one = missing.first else {
                return ("مرشّحين ما كمّلوا بياناتهم ⏳",
                        "\(names.isEmpty ? "بعض المرشّحين" : names) ما كمّلوا. كلّمهم الآن، تصويت \(eventName) ينزل بعد ٥ دقائق حتى لو ما كمّلوا.")
            }
            let left = one.card && !one.place ? "باقي بطاقته" : one.place && !one.card ? "باقي منطقته" : "باقي بطاقته ومنطقته"
            return ("\(names) ما كمّل بياناته ⏳",
                    "\(left). كلّمه الآن، تصويت \(eventName) ينزل بعد ٥ دقائق حتى لو ما كمّل.")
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
            actorName: String? = nil,
            groupName: String? = nil,
            isSeated: Bool = false,
            missing: [Missing] = [],
            isMissingMyself: Bool = false,
            after delay: TimeInterval = PushPreview.afterAction
        ) {
            guard HomeDebugMemberFixture.isEnabled, !PushPreview.isXcodePreview else { return }
            let text = wording(eventName: eventName, actorName: actorName, groupName: groupName,
                               isSeated: isSeated, missing: missing, isMissingMyself: isMissingMyself)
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
                    // Only what send-push puts beside `aps` (apnsData in
                    // apns.ts), so the tap is the production route and nothing
                    // here can flatter it. Lowercased, as Postgres prints a uuid.
                    var info: [String: String] = [:]
                    if let eventID { info["event_id"] = eventID.uuidString.lowercased() }
                    if let workspaceID { info["workspace_id"] = workspaceID.uuidString.lowercased() }
                    content.userInfo = info
                    try await center.add(UNNotificationRequest(
                        identifier: "tamrin.push-preview.\(kind).\(UUID().uuidString)",
                        content: content,
                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
                    ))
                } catch {
                    previewLogger.error("push preview \(kind, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }

        // MARK: Launch arguments

        private static var launchRequestTaken = false

        /// `-demoPush <kind>`, once per launch however often the fixture is
        /// reinstalled. Nil when the argument is absent or names no kind.
        static func takeLaunchRequest() -> PushPreview? {
            guard !launchRequestTaken else { return nil }
            launchRequestTaken = true
            guard let raw = UserDefaults.standard.string(forKey: "demoPush") else { return nil }
            guard let kind = PushPreview(rawValue: raw) else {
                let known = allCases.map(\.rawValue).joined(separator: ", ")
                previewLogger.error("-demoPush \(raw, privacy: .public) is not a push kind. Known: \(known, privacy: .public)")
                return nil
            }
            return kind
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
