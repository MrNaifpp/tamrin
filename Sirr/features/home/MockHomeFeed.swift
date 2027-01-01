import SwiftUI

/// Value types the reskinned Home feed reads, plus `HomeStore` — the real
/// integration layer that loads `WorkspaceService` / `EventService` /
/// `AuthService` records and maps them into these types, leaving the designer
/// views (which read this surface) essentially unchanged.
struct FeedTeam: Identifiable {
    let id: UUID
    let name: String
    let symbol: String
    /// The sport this group plays, as the database stores it. It picks the
    /// folder the exercise artwork is drawn from, and the symbol above is the
    /// server's rendering of the same fact.
    var sport: String = "soccer"
    /// The colour picked with the symbol. Every surface that draws the group's
    /// icon tints it with this, so the choice is the group's identity rather
    /// than a flourish on the creation screen.
    var color: TeamColor = TeamColor.allCases[0]
    let avatarData: Data?
    let memberCount: Int
    var inviteCode: String = "TMRN-000"
    /// The real shareable join link (Universal Link), from WorkspaceRecord.inviteURL.
    var inviteURL: URL? = nil
}

enum FeedTeamRole { case admin, member }
/// The feed's name for the shared model type — kept so the composer and
/// team screens read the same as they always have.
typealias FeedCapacityPolicy = CapacityPolicy
enum FeedScheduleKind { case recurring, oneOff }

/// Where a team trains. A custom venue is one only the team knows — the rest
/// house, the neighbourhood pitch — so it is typed in by hand; a rented one is
/// a commercial pitch that exists on the map, so it is searched for.
enum FeedVenueKind: String, Hashable, CaseIterable {
    case custom, rented

    var title: String {
        switch self {
        case .custom: String(localized: "ملعب مخصص")
        case .rented: String(localized: "ملعب مؤجر")
        }
    }

    var detail: String {
        switch self {
        case .custom: String(localized: "ملعب معروف بينكم وخاص فيكم، مثل ملعب الاستراحة أو ملعب الحي.")
        case .rented: String(localized: "ملعب تجاري تستأجرونه لتمارينكم.")
        }
    }

    var symbol: String {
        switch self {
        case .custom: "house.and.flag.fill"
        case .rented: "sportscourt.fill"
        }
    }
}

/// Scope selected by an organizer when saving edits to a recurring exercise.
/// An occurrence-only edit leaves the weekly template untouched, while a
/// series edit refreshes the template used to generate future occurrences.
enum EventEditScope {
    case occurrenceOnly
    case seriesTemplate

    var rpcValue: String {
        switch self {
        case .occurrenceOnly: "occurrence_only"
        case .seriesTemplate: "series_template"
        }
    }
}

// MARK: - Create-team drafts (mutable UI state for the CreateTeamFlow wizard)

/// The tint behind a group's symbol. Stored by `rawValue` so the choice can be
/// persisted as a string the day the workspace record carries one.
enum TeamColor: String, CaseIterable, Identifiable {
    /// Declaration order is display order, and the first is what a new group
    /// starts as.
    case blue, lime, red, orange, yellow, purple, pink

    var id: String { rawValue }

    var color: Color {
        switch self {
        // Stored as "lime" on older groups; drawn as the success green now.
        case .lime: return TamrinTheme.success
        case .blue: return Color(red: 0.0, green: 0.48, blue: 1.0)
        case .red: return Color(red: 1.0, green: 0.23, blue: 0.19)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.0)
        case .yellow: return Color(red: 1.0, green: 0.8, blue: 0.0)
        case .purple: return Color(red: 0.58, green: 0.44, blue: 0.86)
        case .pink: return Color(red: 1.0, green: 0.25, blue: 0.45)
        }
    }

    /// Lime and yellow are too bright to carry white; the rest are not.
    var symbolColor: Color {
        switch self {
        case .yellow: return TamrinTheme.ink
        default: return .white
        }
    }
}

struct TeamDraft {
    var teamName = ""
    var teamSymbol = "figure.soccer"
    var teamColor: TeamColor = TeamColor.allCases[0]
    var avatarData: Data?
    var plans: [PlanDraft] = []
    var startDate = Date.now
}

/// Where "تمرين جديد" put the new event.
enum CreateTeamOutcome {
    /// A new group; the flow goes on to its invite link.
    case newTeam(FeedTeam)
    /// Into one of the organizer's existing groups; the flow closes.
    case existingTeam(UUID)
}

struct PlanDraft: Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var weekdays: Set<Int> = []
    var startTime = Calendar.current.date(from: DateComponents(hour: 20)) ?? .now
    var endTime = Calendar.current.date(from: DateComponents(hour: 21, minute: 30)) ?? .now
    var locationName = ""
    var locationAddress = ""
    /// Custom venues have no map entry, so the organizer may paste a Google
    /// Maps link instead. Optional, and only ever filled for `.custom`.
    var mapsURL = ""
    /// Set when the organizer edits the link or picks another venue, so an
    /// edit that never loaded the saved link cannot wipe it.
    var mapsURLChanged = false
    var venueKind: FeedVenueKind = .custom
    var latitude = 24.7136
    var longitude = 46.6753
    var capacity = 12
    var capacityPolicy: FeedCapacityPolicy = .waitlist
    /// Total venue rental cost. The per-player contribution is always derived
    /// from this value and `capacity`; organizers never type the contribution.
    var totalVenueCost = 0.0
    /// Every collection method the organizer accepts for this training session.
    /// One provider appears at most once; its draft carries the destination data.
    var paymentMethods: [PaymentMethodDraft] = []
    var scheduleKind: FeedScheduleKind = .recurring
    var oneOffDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now

    var pricePerPerson: Double {
        guard capacity > 0 else { return 0 }
        // `events.total_price` is stored in whole riyals, so derive from the
        // same rounded value the server will persist.
        return totalVenueCost.rounded() / Double(capacity)
    }
}

struct FeedTeamMember: Identifiable {
    let id: UUID
    let displayName: String
    let role: FeedTeamRole
    let isPending: Bool
    /// The member's profile photo. It always came back from the members RPC;
    /// the mapping used to drop it, so this list drew initials for people the
    /// exercise roster drew properly.
    var avatarUrl: String? = nil
    /// Their position, so the member list can open a sheet that knows how to
    /// weight a rating.
    var position: String = ""
    /// The card they published. Theirs, not a session's: it opens from the
    /// member list whether or not they are registered for anything.
    var playerCardURL: String? = nil
}

extension FeedTeamMember {
    /// The organizer always leads every member list. Within the organizer and
    /// member groups, Arabic-script names come first, followed by names written
    /// in English/another script, with locale-aware alphabetical ordering.
    nonisolated static func nameComesBefore(_ lhs: FeedTeamMember, _ rhs: FeedTeamMember) -> Bool {
        switch (lhs.role, rhs.role) {
        case (.admin, .member): return true
        case (.member, .admin): return false
        default: break
        }

        let lhsAlphabet = alphabetRank(for: lhs.displayName)
        let rhsAlphabet = alphabetRank(for: rhs.displayName)
        if lhsAlphabet != rhsAlphabet { return lhsAlphabet < rhsAlphabet }

        let comparison = collationName(for: lhs.displayName).compare(
            collationName(for: rhs.displayName),
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive, .numeric],
            range: nil,
            locale: .tamrin
        )
        if comparison != .orderedSame { return comparison == .orderedAscending }

        // Keep equal-looking names deterministic across refreshes.
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// Leading spaces, punctuation, emoji and digits do not decide the
    /// alphabet. The first real letter does; names without letters come last.
    nonisolated private static func alphabetRank(for name: String) -> Int {
        guard let firstLetter = name.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else {
            return 2
        }
        return isArabicScript(firstLetter) ? 0 : 1
    }

    /// Decorations before a name (emoji, @, a jersey number) should not move
    /// it ahead of the first Arabic letter when the list is alphabetized.
    nonisolated private static func collationName(for name: String) -> String {
        guard let firstLetter = name.firstIndex(where: { character in
            character.unicodeScalars.contains(where: { $0.properties.isAlphabetic })
        }) else {
            return name
        }
        return String(name[firstLetter...])
    }

    nonisolated private static func isArabicScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0600...0x06FF,
             0x0750...0x077F,
             0x0870...0x089F,
             0x08A0...0x08FF,
             0xFB50...0xFDFF,
             0xFE70...0xFEFF,
             0x1EE00...0x1EEFF:
            return true
        default:
            return false
        }
    }
}

/// Training-plan template a team runs. Backs the team-details page.
struct FeedPlan: Identifiable {
    let id: UUID
    let name: String
    let weekdays: [Int]        // 1 = Sunday … 7 = Saturday
    let startTime: Date
    let endTime: Date
    let startDate: Date
    let endDate: Date?
    let price: Double
    let totalVenueCost: Double
    let currency: String
    let capacity: Int
    let capacityPolicy: FeedCapacityPolicy
    let latitude: Double
    let longitude: Double
    let locationName: String
    let locationAddress: String
    /// The upcoming event this plan was synthesized from (edit target), and
    /// its weekly-series template when the event is recurring.
    var sourceEventID: UUID? = nil
    var sourceTemplateID: UUID? = nil
    var paymentMethods: [PaymentMethodDraft] = []
}

enum FeedRegStatus {
    /// Seat confirmed: free, or the organizer said the money arrived.
    case registered
    /// Seat held, share not paid yet. The seat counts and cannot be taken by
    /// anyone else — only the money is outstanding.
    case awaitingPayment
    /// The payer said they transferred; the organizer has not confirmed it.
    case paymentPending
    case waitlisted
}

enum FeedMemberResponse: String {
    case invited
    case declined
}

enum MemberEventParticipation {
    case available
    case full
    case registered
    /// Registered, but the share is still owed.
    case awaitingPayment
    case paymentPending
    case waitlisted
    case declined
    /// Asked to join a manually approved exercise; the organizer has not
    /// answered.
    case requested
    case requestDeclined
    case cancelled
    case unavailable
}

struct FeedMember: Identifiable {
    let id: UUID
    let name: String
    var status: FeedRegStatus
    var userId: UUID? = nil
    var addedBy: UUID? = nil
    /// Seated by the organizer typing a name. Such a person has no account and
    /// cannot withdraw themselves, so only the organizer can free the seat.
    var isManual: Bool = false
    /// When they took the seat, for the player's detail sheet.
    var joinedAt: Date? = nil
    /// Profile photo, shown large at the top of the player's detail sheet.
    var avatarUrl: String? = nil
    /// Their published player card, for teammates' detail sheets.
    var playerCardURL: String? = nil
    /// The position from their profile, verbatim — the detail sheet leads with
    /// it, and it decides how their rating's Overall is weighted. Empty for a
    /// guest, or for anyone who never picked one.
    var position: String = ""
    /// Last payment nudge the organizer sent them, which the sheet's reminder
    /// button counts an hour from. Only the organizer's roster carries it.
    var paymentReminderSentAt: Date? = nil

    var paymentOwnerId: UUID? { userId ?? addedBy }
    var isGuest: Bool { userId == nil }
}

struct FeedOccurrence: Identifiable {
    let id: UUID
    let title: String
    let startAt: Date
    /// Explicit finish when the backend has one. Legacy exercises fall back
    /// to `startAt` when deciding whether they belong in the archive.
    var endAt: Date? = nil
    let locationName: String
    let capacity: Int
    let price: Double        // 0 == free
    var isCancelled: Bool
    let artIndex: Int        // cycles ExerciseArt1..3
    /// The pitch on the map, when the organizer picked one — what the
    /// directions button hands to a maps app.
    var latitude: Double? = nil
    var longitude: Double? = nil
    /// Weekly-series flags (rolling model: one upcoming occurrence at a time).
    var isRecurring: Bool = false
    var templateId: UUID? = nil
    var paymentMethodIds: [UUID] = []
    /// Nil means the organizer has not sent this exercise to the group yet.
    /// Existing rows are backfilled by the invitation migration so they keep
    /// their previous visibility.
    var publishedAt: Date? = nil
    var cancelledAt: Date? = nil
    var cancellationReasonCode: String? = nil
    var cancellationReasonText: String? = nil
    /// Persists the organizer's payment request on the event itself so a
    /// registered player can always return to the transfer details.
    var paymentReminderSentAt: Date? = nil
    var memberResponse: FeedMemberResponse? = nil
    /// Personal feed metadata: this finished occurrence stays on the current
    /// shelf until this member declares that their contribution was paid.
    var requiresPaymentAction: Bool = false
    /// What happens once every seat is taken: a reserve list the organizer
    /// opened, or a closed door. Defaults to the reserve list, which is what
    /// every event did before the choice existed.
    var capacityPolicy: FeedCapacityPolicy = .waitlist
    var registrationLocked = false
    /// Nil is open from publish. The rule that produced it, and the other
    /// registration choices, travel in `registrationSettings`.
    var registrationOpensAt: Date? = nil
    var registrationSettings: RegistrationSettings = .standard

    /// Compatibility convenience for surfaces that only need a representative
    /// method (the participant flow always uses `paymentMethodIds`).
    var paymentMethodId: UUID? { paymentMethodIds.first }
    var isPublished: Bool { publishedAt != nil }
    var effectiveEndAt: Date { endAt ?? startAt }
    func isPast(relativeTo date: Date = .now) -> Bool {
        effectiveEndAt < date
    }
    /// When a share nobody paid stops being owed: a day after the start, by
    /// `waive_expired_event_debts()` on the server. Change them together.
    var shareLapsesAt: Date { startAt.addingTimeInterval(24 * 60 * 60) }
    func isRegistrationOpen(at date: Date = .now) -> Bool {
        registrationOpensAt.map { $0 <= date } ?? true
    }
    var hasCancellationReason: Bool {
        cancellationReasonText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || cancellationReasonCode != nil
    }
}

// MARK: - HomeStore (real backend-backed store)

@MainActor
@Observable
final class HomeStore {
    // Surface the designer views read (same names as the old mock).
    var teams: [FeedTeam] = []
    var selectedTeamID: UUID = UUID()          // dummy until the first workspace loads
    var occurrencesByTeam: [UUID: [FeedOccurrence]] = [:]
    /// Loaded independently and lazily from the live/upcoming feed. Keeping
    /// history out of `occurrencesByTeam` prevents Home bootstrap from doing
    /// roster work for every exercise a workspace has ever held.
    var pastOccurrencesByTeam: [UUID: [FeedOccurrence]] = [:]
    @ObservationIgnored var sessionArt = SessionArt()
    var plansByTeam: [UUID: [FeedPlan]] = [:]
    var membersByTeam: [UUID: [FeedTeamMember]] = [:]
    /// Joining by the admin's approval (HomeStore+JoinRequests.swift). Keyed
    /// by group rather than hung on FeedTeam: `teams` is rebuilt on every
    /// workspace load, and a field on the team would be wiped each time.
    var joinPolicyByTeam: [UUID: GroupJoinPolicy] = [:]
    /// The admin's list, once it has been read.
    var joinRequestsByTeam: [UUID: [FeedJoinRequest]] = [:]
    /// How many are waiting, as the group itself reports it. Arrives with the
    /// workspaces, so the dot can show before any list is read.
    var pendingJoinCountByTeam: [UUID: Int] = [:]
    var profileName: String = ""
    var playerPosition: String = ""
    /// Where I am from, as I put it on my profile. Also kept on the device, so
    /// it survives without a server (previews, the demo fixtures, offline).
    var hometown: Hometown? = HomeStore.cachedHometown
    /// Sports I added on my profile and my position in each. Football's
    /// position also lives in `playerPosition`; see `HomeStore+Sports`.
    var mySports: [MySport] = []
    var avatarData: Data? = nil
    // The picture my card gives my profile: see HomeStore+CardPhoto.swift.
    /// The one it offers, once it has been made.
    var cardPhoto: Data?
    /// The picture on my profile is the card's, so it changes with it.
    var wearsCardPhoto = false
    /// I removed it, so it does not come back by itself.
    var turnedDownCardPhoto = false
    var stcPayNumber: String? = nil
    var paymentMethodsByTeam: [UUID: [PaymentMethodRecord]] = [:]

    var isLoading = false
    var errorMessage: String?
    /// Becomes true only after Home has received an authoritative upcoming
    /// snapshot. Until then, an empty shelf can mean "offline" rather than
    /// "no workouts", so consumers must not erase persisted system state.
    private(set) var hasAuthoritativeUpcomingSnapshot = false
    private(set) var isLoadingPastOccurrences = false
    private(set) var isLoadingMorePastOccurrences = false
    /// History failures are intentionally isolated from `errorMessage`: the
    /// upcoming Home feed remains usable even if this optional shelf fails.
    private(set) var pastOccurrencesError: String?
    /// A later-page failure has a different retry path from the first page or
    /// a refresh. Keeping it separate prevents the archive from accidentally
    /// restarting when the person only needs the next page retried.
    private(set) var pastLoadMoreError: String?

    /// Set by DesignerHomeView so selection changes persist to AppState and the
    /// profile screen can sign out.
    var onSelectWorkspace: ((UUID?) -> Void)?
    var onLogout: (() -> Void)?
    /// Throws so the settings sheet can report the reason instead of silently
    /// dropping the user back to Home with the account still alive.
    var onDeleteAccount: (() async throws -> Void)?

    // Backend context / derived caches.
    private(set) var currentUserID: UUID?
    private var ownerByTeam: [UUID: UUID] = [:]
    /// The stored profile photo, so every avatar in the app can show it
    /// without each screen re-fetching the profile row.
    var avatarUrl: String?
    /// My row has been read this session, so a picture missing from it is
    /// one I do not have.
    @ObservationIgnored var hasReadProfile = false
    @ObservationIgnored var hasPublishedCard = false
    @ObservationIgnored var profileWrites: Task<Void, Never>?
    /// Mapped roster + my status per event id (source for the detail page).
    private var rosterCache: [UUID: [FeedMember]] = [:]
    /// «خواطر التشكيلة» per exercise, as the server last answered it.
    var lineupTalkByEvent: [UUID: LineupTalk] = [:]
    /// Reactions on each seat, per exercise.
    var registrationReactionsByEvent: [UUID: [UUID: SeatReactions]] = [:]
    #if DEBUG
    private var debugRatingChanges: [UUID: PlayerRatingChange] = [:]
    private var debugLocalTeamIDs: Set<UUID> = []
    #endif
    private var myEventStatus: [UUID: FeedRegStatus] = [:]
    /// My own request on a manually approved exercise. Kept apart from
    /// `myEventStatus`: a request holds no seat and counts toward nothing.
    private var myRequestByEvent: [UUID: MyRegistrationRequestStatus] = [:]
    /// Organizer-only, in name order.
    private var requestsByEvent: [UUID: [FeedRegistrationRequest]] = [:]
    private var rosterLoadFailedEventIDs: Set<UUID> = []
    private var memberResponseByEvent: [UUID: FeedMemberResponse] = [:]
    /// Organizer-only invitation responses, fetched for the cards currently
    /// visible on Home. Members never request or retain this list.
    private var memberResponseRecordsByEvent: [UUID: [EventMemberResponseRecord]] = [:]
    /// Original records are retained so editing a card opens that exact event,
    /// rather than the first synthesized plan in the workspace.
    private var eventRecordsByID: [UUID: EventRecord] = [:]
    /// The pasted venue link per event, "" when there is none. Filled when a
    /// workout's page opens, so the editor and the Hudhud button both have it.
    private(set) var mapLinksByEventID: [UUID: String] = [:]
    /// A successful empty response is still loaded. Tracking this separately
    /// avoids requesting an empty workspace's history on every presentation.
    private var loadedPastTeamIDs: Set<UUID> = []
    /// Offset pagination is scoped to the fixed boundary used for each
    /// workspace's current archive session. A forced refresh commits a new
    /// boundary/cursor only after that workspace's first page succeeds.
    private var pastBoundaryByTeam: [UUID: Date] = [:]
    private var pastOffsetByTeam: [UUID: Int] = [:]
    private var exhaustedPastTeamIDs: Set<UUID> = []

    /// Preview/testing stores skip all network calls.
    let isPreview: Bool

    /// The member journey fixture is compiled only into Debug builds. These
    /// checks stay available in Release as constant-false helpers, keeping all
    /// backend guards easy to audit at each mutation boundary.
    private func isDebugMemberFixtureTeam(_ teamID: UUID) -> Bool {
        #if DEBUG
        return debugLocalTeamIDs.contains(teamID) || CommunityScheduleFixture.teamIDs.contains(teamID)
            || teamID == HomeDebugMemberFixture.teamID
            || teamID == HomeDebugMemberFixture.paidMemberTeamID
            || teamID == HomeDebugMemberFixture.ownerTeamID
            || teamID == HomeDebugMemberFixture.volleyTeamID
            || teamID == HomeDebugMemberFixture.basketTeamID
            || teamID == HomeDebugMemberFixture.padelTeamID
            || teamID == HomeDebugMemberFixture.opensLaterTeamID
            || teamID == HomeDebugMemberFixture.manualTeamID
            || teamID == HomeDebugMemberFixture.guestsOffTeamID
        #else
        return false
        #endif
    }

    /// Lineup talk on a preview or fixture exercise never reaches the server.
    func usesLocalLineupTalk(for eventID: UUID) -> Bool {
        isPreview || isDebugMemberFixtureEvent(eventID)
    }

    /// The same question about a group: its join policy and the people
    /// waiting on it are answered here, never by the server.
    func usesLocalGroupData(for teamID: UUID) -> Bool {
        isPreview || isDebugMemberFixtureTeam(teamID)
    }

    private func isDebugMemberFixtureEvent(_ eventID: UUID) -> Bool {
        #if DEBUG
        return occurrencesByTeam.contains { isDebugMemberFixtureTeam($0.key) && $0.value.contains { $0.id == eventID } }
            || eventID == HomeDebugMemberFixture.matchAwardEventID
            || eventID == HomeDebugMemberFixture.cardsEventID
            || eventID == HomeDebugMemberFixture.paymentReviewPastEventID
            || eventID == HomeDebugMemberFixture.eventID
            || eventID == HomeDebugMemberFixture.paidMemberEventID
            || eventID == HomeDebugMemberFixture.ownerEventID
            || eventID == HomeDebugMemberFixture.volleyOpenEventID
            || eventID == HomeDebugMemberFixture.volleyLeagueEventID
            || eventID == HomeDebugMemberFixture.basketEventID
            || eventID == HomeDebugMemberFixture.padelEventID
            || eventID == HomeDebugMemberFixture.volleyPastEventID
            || eventID == HomeDebugMemberFixture.basketPastEventID
            || eventID == HomeDebugMemberFixture.padelPastEventID
        #else
        return false
        #endif
    }

    // MARK: Derived (same surface the views used on the mock)
    var currentTeam: FeedTeam? { teams.first { $0.id == selectedTeamID } }
    /// Owner (admin) of the selected workspace — gates edit / series / delete /
    /// invite affordances. Server-side RPCs enforce the same rule.
    var isCurrentTeamOwner: Bool {
        guard let uid = currentUserID else { return false }
        return ownerByTeam[selectedTeamID] == uid
    }
    var occurrences: [FeedOccurrence] { occurrencesByTeam[selectedTeamID] ?? [] }

    /// Every cached exercise the signed-in person is part of, whichever group
    /// it belongs to and whether they run it or just play in it, nearest date
    /// first. History joins this list only after its lazy load, while duplicate
    /// ids from an event crossing the live/history boundary collapse to one.
    /// A workout another screen asked Home to open, e.g. the unpaid one a
    /// refused registration points at. Home presents it and clears this.
    var requestedOccurrenceID: UUID?

    func occurrence(withID id: UUID) -> FeedOccurrence? {
        allOccurrences.first { $0.id == id }
    }

    var allOccurrences: [FeedOccurrence] {
        let activeTeamIDs = Set(teams.map(\.id))
        var byID: [UUID: FeedOccurrence] = [:]
        for teamID in activeTeamIDs {
            for occurrence in pastOccurrencesByTeam[teamID] ?? [] {
                byID[occurrence.id] = occurrence
            }
            // The live endpoint is refreshed more often, so let its copy win
            // during the narrow moment an exercise can appear in both feeds.
            for occurrence in occurrencesByTeam[teamID] ?? [] {
                byID[occurrence.id] = occurrence
            }
        }
        return byID.values.sorted {
            if $0.startAt != $1.startAt { return $0.startAt < $1.startAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// A workspace remains reachable independently of the dates it contains.
    /// A missing cache is a failed/unattempted load, not an empty schedule.
    func teamsWithoutUpcomingOccurrences(at date: Date = .now) -> [FeedTeam] {
        teams.filter { team in
            guard let events = occurrencesByTeam[team.id] else { return false }
            return !events.contains { !$0.isCancelled && !$0.isPast(relativeTo: date) }
        }
    }

    func focusTeam(id: UUID) {
        guard teams.contains(where: { $0.id == id }), selectedTeamID != id else { return }
        selectedTeamID = id
        onSelectWorkspace?(id)
    }

    func newSessionDraft(for teamID: UUID) -> PlanDraft {
        var draft = PlanDraft()
        draft.name = teams.first { $0.id == teamID }?.name ?? ""
        draft.scheduleKind = .oneOff
        draft.startTime = Date.now.addingTimeInterval(3 * 3600)
        draft.oneOffDate = draft.startTime
        draft.endTime = draft.startTime.addingTimeInterval(90 * 60)
        draft.paymentMethods = methods(for: teamID).map(\.asDraft)
        return draft
    }

    /// Historical exercises across active workspaces, newest first. The
    /// server bounds each workspace's result; this final id map also protects
    /// the UI from duplicates if a backend row is ever returned twice.
    var allPastOccurrences: [FeedOccurrence] {
        let activeTeamIDs = Set(teams.map(\.id))
        var byID: [UUID: FeedOccurrence] = [:]
        for teamID in activeTeamIDs {
            for occurrence in pastOccurrencesByTeam[teamID] ?? [] {
                byID[occurrence.id] = occurrence
            }
        }
        return byID.values.sorted { $0.startAt > $1.startAt }
    }

    func pastOccurrences(for teamID: UUID) -> [FeedOccurrence] {
        (pastOccurrencesByTeam[teamID] ?? []).sorted { $0.startAt > $1.startAt }
    }

    /// True only after every workspace currently on Home has produced either
    /// a history page or a successful empty response.
    var hasLoadedPastOccurrences: Bool {
        Set(teams.map(\.id)).isSubset(of: loadedPastTeamIDs)
    }

    /// At least one active workspace has another bounded archive page.
    var canLoadMorePastOccurrences: Bool {
        teams.contains { team in
            loadedPastTeamIDs.contains(team.id)
                && !exhaustedPastTeamIDs.contains(team.id)
        }
    }

    /// The group an exercise belongs to. Home mixes groups on one shelf, so
    /// nothing can assume the selected one any more.
    func team(for occurrence: FeedOccurrence) -> FeedTeam? {
        guard let teamID = teamID(for: occurrence) else { return nil }
        return teams.first { $0.id == teamID }
    }

    func teamID(for occurrence: FeedOccurrence) -> UUID? {
        if let liveTeamID = occurrencesByTeam.first(where: {
            $0.value.contains(where: { $0.id == occurrence.id })
        })?.key {
            return liveTeamID
        }
        return pastOccurrencesByTeam.first(where: {
            $0.value.contains(where: { $0.id == occurrence.id })
        })?.key
    }

    /// Whether the signed-in person runs the group this exercise belongs to.
    func isOwner(of occurrence: FeedOccurrence) -> Bool {
        guard let teamID = teamID(for: occurrence) else { return false }
        return isOwner(ofTeamID: teamID)
    }

    func isOwner(ofTeamID teamID: UUID) -> Bool {
        guard let uid = currentUserID else { return false }
        return ownerByTeam[teamID] == uid
    }

    /// Points the store's group-scoped surface at the card in front of the
    /// person, without reloading: every team's data is already in memory, and
    /// the actions on a card read `selectedTeamID` to know whose rules apply.
    func focusTeam(for occurrence: FeedOccurrence) {
        guard let teamID = teamID(for: occurrence), teamID != selectedTeamID else { return }
        selectedTeamID = teamID
        onSelectWorkspace?(teamID)
    }
    func plans(for teamID: UUID) -> [FeedPlan] {
        plansByTeam[teamID] ?? []
    }

    func members(for teamID: UUID) -> [FeedTeamMember] {
        membersByTeam[teamID] ?? []
    }

    func methods(for teamID: UUID) -> [PaymentMethodRecord] {
        let newestFirst = (paymentMethodsByTeam[teamID] ?? []).sorted { $0.createdAt > $1.createdAt }
        var seen: Set<PaymentProvider> = []
        return newestFirst.filter { seen.insert($0.provider).inserted }
    }

    /// The organizer's payment options across every group they own, newest
    /// per provider. A brand-new group has none of its own yet, so its first
    /// exercise starts from what the organizer already uses elsewhere.
    func savedPaymentMethodDrafts() async -> [PaymentMethodDraft] {
        guard !isPreview, let uid = currentUserID else { return [] }
        var all: [PaymentMethodRecord] = []
        for (teamID, owner) in ownerByTeam where owner == uid && !isDebugMemberFixtureTeam(teamID) {
            if let loaded = paymentMethodsByTeam[teamID], !loaded.isEmpty {
                all += loaded
            } else if let fetched = try? await ManualPaymentService.shared.getMyWorkspaceMethods(workspaceId: teamID) {
                paymentMethodsByTeam[teamID] = fetched
                all += fetched
            }
        }
        var seen: Set<PaymentProvider> = []
        return all
            .sorted { $0.createdAt > $1.createdAt }
            .filter { seen.insert($0.provider).inserted }
            .map(\.asDraft)
    }

    var teamPlans: [FeedPlan] { plans(for: selectedTeamID) }
    var teamMembers: [FeedTeamMember] { members(for: selectedTeamID) }
    func methodsForCurrentTeam() -> [PaymentMethodRecord] {
        methods(for: selectedTeamID)
    }

    func roster(for occurrence: FeedOccurrence) -> [FeedMember] { rosterCache[occurrence.id] ?? [] }
    func registeredCount(for occurrence: FeedOccurrence) -> Int {
        roster(for: occurrence).filter { $0.status != .waitlisted }.count
    }
    func waitlistCount(for occurrence: FeedOccurrence) -> Int {
        waitlistMembers(for: occurrence).count
    }

    /// Everyone queued for a seat, in the order the server will promote them.
    /// The roster RPC already returns waiters after the seated players and
    /// oldest-first among themselves, so position in this array is position in
    /// the queue.
    func waitlistMembers(for occurrence: FeedOccurrence) -> [FeedMember] {
        roster(for: occurrence).filter { $0.status == .waitlisted }
    }

    /// Puts the current user in the queue for a full session.
    func joinWaitlist(_ occurrence: FeedOccurrence) async -> RegistrationOutcome {
        guard let uid = currentUserID else { return .failure(String(localized: "يجب تسجيل الدخول أولاً.")) }
        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            myEventStatus[occurrence.id] = .waitlisted
            #if DEBUG
            if !isPreview { previewReservePush(for: occurrence) }
            #endif
            return .success
        }
        do {
            try await STCPayService.shared.joinWaitlist(eventId: occurrence.id, userId: uid)
            await reloadRoster(occurrence.id)
            return .success
        } catch {
            if let unpaid = PaymentOwed.unpaidEventID(in: error) {
                return .paymentOwed(eventId: unpaid)
            }
            return .failure(error.localizedDescription)
        }
    }
    func myRegistration(for occurrence: FeedOccurrence) -> FeedMember? {
        guard let status = myEventStatus[occurrence.id] else { return nil }
        return FeedMember(id: currentUserID ?? occurrence.id, name: profileName.isEmpty ? String(localized: "أنا") : profileName, status: status)
    }
    func declinedResponses(for occurrence: FeedOccurrence) -> [EventMemberResponseRecord] {
        guard isCurrentTeamOwner else { return [] }
        return (memberResponseRecordsByEvent[occurrence.id] ?? []).filter {
            $0.status == FeedMemberResponse.declined.rawValue
        }
    }

    func participationState(for occurrence: FeedOccurrence) -> MemberEventParticipation {
        if occurrence.isCancelled { return .cancelled }
        if rosterLoadFailedEventIDs.contains(occurrence.id), myEventStatus[occurrence.id] == nil {
            return .unavailable
        }
        switch myEventStatus[occurrence.id] {
        case .registered: return .registered
        case .awaitingPayment: return .awaitingPayment
        case .paymentPending: return .paymentPending
        case .waitlisted: return .waitlisted
        case nil:
            if let request = myRequestByEvent[occurrence.id] {
                return request == .pending ? .requested : .requestDeclined
            }
            if memberResponseByEvent[occurrence.id] == .declined || occurrence.memberResponse == .declined {
                return .declined
            }
            let isFull = occurrence.capacity > 0 && registeredCount(for: occurrence) >= occurrence.capacity
            return isFull ? .full : .available
        }
    }

    // MARK: Init
    init() { isPreview = false }
    private init(previewSeed: Bool) { isPreview = true; seedPreview() }
    static var preview: HomeStore { HomeStore(previewSeed: true) }

    #if DEBUG
    private var paymentArchiveDemoNext: FeedOccurrence?

    /// An isolated, repeatable payment handoff. Restarting the demo restores
    /// yesterday's unpaid occurrence; its successor is unlocked only on pay.
    static var paymentArchivePreview: HomeStore {
        let store = paymentRequestPreview
        let now = Date.now
        let teamID = HomeDebugMemberFixture.paidMemberTeamID
        let old = FeedOccurrence(
            id: HomeDebugMemberFixture.paidMemberEventID,
            title: "تجربة انتقال القطة",
            startAt: now.addingTimeInterval(-86400),
            endAt: now.addingTimeInterval(-79200),
            locationName: "ملعب الندى",
            capacity: 16, price: 30, isCancelled: false, artIndex: 3,
            isRecurring: true,
            templateId: HomeDebugMemberFixture.paidMemberTemplateID,
            paymentMethodIds: HomeDebugMemberFixture.paymentMethodIDs,
            publishedAt: now.addingTimeInterval(-172800),
            paymentReminderSentAt: now.addingTimeInterval(-3600),
            requiresPaymentAction: true
        )
        store.occurrencesByTeam = [teamID: [old]]
        store.pastOccurrencesByTeam = [teamID: [old]]
        store.setMyStatus(.awaitingPayment, on: old)
        store.paymentArchiveDemoNext = FeedOccurrence(
            id: HomeDebugMemberFixture.eventID,
            title: old.title,
            startAt: now.addingTimeInterval(6 * 86400),
            endAt: now.addingTimeInterval(6 * 86400 + 7200),
            locationName: old.locationName,
            capacity: old.capacity, price: old.price,
            isCancelled: false, artIndex: old.artIndex,
            isRecurring: true, templateId: old.templateId,
            paymentMethodIds: old.paymentMethodIds,
            publishedAt: now
        )
        return store
    }

    /// Deterministic member-side screen for visually checking the persistent
    /// contribution entry point added in T-40. It never reaches Supabase.
    static var paymentRequestPreview: HomeStore {
        let store = HomeStore(previewSeed: true)
        let memberID = store.currentUserID ?? HomeDebugMemberFixture.memberFallbackID
        let team = HomeDebugMemberFixture.paidMemberTeam
        var occurrence = HomeDebugMemberFixture.paidMemberOccurrence()
        occurrence.paymentReminderSentAt = .now

        store.teams = [team]
        store.selectedTeamID = team.id
        store.ownerByTeam[team.id] = HomeDebugMemberFixture.organizerID
        store.membersByTeam[team.id] = HomeDebugMemberFixture.members(
            currentUserID: memberID,
            profileName: store.profileName
        )
        store.occurrencesByTeam = [team.id: [occurrence]]
        store.rosterCache = [occurrence.id: HomeDebugMemberFixture.paidMemberRoster(
            currentUserID: memberID,
            profileName: store.profileName
        )]
        store.myEventStatus[occurrence.id] = .registered
        return store
    }

    /// Member-side roster with a guest linked to a named teammate. This proves
    /// the T-46 attribution UI without creating any backend participant rows.
    static var guestAttributionPreview: HomeStore {
        let store = paymentRequestPreview
        guard let occurrence = store.occurrences.first else { return store }
        store.rosterCache[occurrence.id, default: []].insert(
            FeedMember(
                id: UUID(uuidString: "F3B00000-0000-4000-8000-000000000099")!,
                name: "ضيف سلمان",
                status: .registered,
                addedBy: HomeDebugMemberFixture.salmanID,
                joinedAt: .now
            ),
            at: 0
        )
        return store
    }

    /// Member-side fixture with no personal participant row. Used to verify
    /// that a guest-only request is explicit about not reserving or charging
    /// a seat for the current member.
    static var guestOnlyRegistrationPreview: HomeStore {
        let store = paymentRequestPreview
        guard let occurrence = store.occurrences.first else { return store }
        store.rosterCache[occurrence.id]?.removeAll {
            $0.userId == store.currentUserID
        }
        store.myEventStatus[occurrence.id] = nil
        return store
    }
    #endif

    #if DEBUG
    /// Installs a realistic non-admin team beside live workspaces without ever
    /// creating corresponding backend records. Existing local participation is
    /// preserved across refreshes so register/decline/withdraw can be tested.
    /// The organizer's group alone, with the player-cards exercise ahead
    /// and «تمرين رجل المباراة» among the played ones. Every other fixture
    /// group and tryout is left out, and so is any real group.
    private func installFocusedFixture(fixtureUserID: UUID) {
        let ownerTeamID = HomeDebugMemberFixture.ownerTeamID
        teams = [HomeDebugMemberFixture.ownerTeam]
        selectedTeamID = ownerTeamID
        ownerByTeam[ownerTeamID] = fixtureUserID
        membersByTeam[ownerTeamID] = HomeDebugMemberFixture.ownerTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )
        let cards = HomeDebugMemberFixture.cardsOccurrence()
        let award = HomeDebugMemberFixture.matchAwardOccurrence()
        let owed = HomeDebugMemberFixture.paymentReviewPastOccurrence()
        let old = HomeDebugMemberFixture.oldAwardOccurrences()
        occurrencesByTeam = [ownerTeamID: [cards, award, owed] + old]
        pastOccurrencesByTeam = [ownerTeamID: [award, owed] + old]
        plansByTeam[ownerTeamID] = []
        paymentMethodsByTeam[ownerTeamID] = []
        rosterCache[cards.id] = HomeDebugMemberFixture.cardsRoster()
        myEventStatus[cards.id] = .registered
        let roster = HomeDebugMemberFixture.matchAwardRoster()
        for session in [award] + old {
            rosterCache[session.id] = roster
            myEventStatus[session.id] = .registered
        }
        rosterCache[owed.id] = HomeDebugMemberFixture.paymentReviewPastRoster()
        installFixtureSportGroup(
            HomeDebugMemberFixture.padelTeam,
            fixtureUserID: fixtureUserID,
            occurrences: [(HomeDebugMemberFixture.joinRequestsTryout(),
                           Array(HomeDebugMemberFixture.padelRoster().prefix(5)))]
        )
        installJoinRequestsFixture()
        if LineupStore.cached(eventID: award.id) == nil {
            LineupStore.save(LineupPlan(first: Array(roster.prefix(8).map(\.id)),
                                       second: Array(roster.suffix(8).map(\.id))),
                             positions: LineupPositions(), eventID: award.id)
        }
        for index in occurrencesByTeam[ownerTeamID, default: []].indices {
            occurrencesByTeam[ownerTeamID]?[index].latitude = 24.7743 - Double(index) * 0.011
            occurrencesByTeam[ownerTeamID]?[index].longitude = 46.7386 + Double(index) * 0.011
        }
    }

    private func installDebugMemberFixtureIfNeeded() {
        // Off unless the scheme asks for it: see HomeDebugMemberFixture.isEnabled.
        guard HomeDebugMemberFixture.isEnabled else { return }

        // Fixture mode also works with a clean simulator that has never logged
        // in. Give that run one stable local identity so the owner scenario is
        // genuinely an owner and rating never mistakes another player for me.
        if currentUserID == nil {
            currentUserID = HomeDebugMemberFixture.memberFallbackID
        }
        if profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profileName = "حساب التجربة"
        }
        if playerPosition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            playerPosition = "وسط"
        }
        let fixtureUserID = currentUserID ?? HomeDebugMemberFixture.memberFallbackID
        HomeDebugMemberFixture.matchAwardSelf = (fixtureUserID, profileName, position(in: .football) ?? "وسط")
        // `-demoNominee`: starts me over, and the store read my place before that.
        MatchAwardModel.scenarioModel.demoPrepareNominee()
        hometown = Self.cachedHometown
        restoreDemoPhoto()

        // `-demoFocus`: Home holds only what is being worked on now: the man
        // of the match, the player cards and an ended session still owed for in
        // the group I run, and the padel group with people asking to join.
        if HomeDebugMemberFixture.isFocused {
            installFocusedFixture(fixtureUserID: fixtureUserID)
            previewLaunchPushIfAsked()
            return
        }

        let teamID = HomeDebugMemberFixture.teamID
        if !teams.contains(where: { $0.id == teamID }) {
            teams.append(HomeDebugMemberFixture.team)
        }
        ownerByTeam[teamID] = HomeDebugMemberFixture.organizerID
        membersByTeam[teamID] = HomeDebugMemberFixture.memberTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )

        // The upcoming shelf holds only the feature tryouts: see
        // HomeDebugMemberFixture+FeatureTryouts.swift.
        if occurrencesByTeam[teamID] == nil {
            let free = HomeDebugMemberFixture.ratingTryout()
            occurrencesByTeam[teamID] = [free]
            plansByTeam[teamID] = [HomeDebugMemberFixture.plan(for: free)]
            paymentMethodsByTeam[teamID] = []
            rosterCache[free.id] = HomeDebugMemberFixture.ratingTryoutRoster()
            myEventStatus[free.id] = nil
            memberResponseByEvent[free.id] = .invited
        }

        // A full exercise that has no seat for me, so the reserve button and
        // the pushes behind it can be tried. Added if missing rather than
        // seeded with the group, so it reaches a store that already holds it.
        // See HomeDebugMemberFixture+ReserveTryout.swift.
        let reserve = HomeDebugMemberFixture.reserveTryout()
        if !(occurrencesByTeam[teamID] ?? []).contains(where: { $0.id == reserve.id }) {
            occurrencesByTeam[teamID, default: []].append(reserve)
            plansByTeam[teamID, default: []].append(HomeDebugMemberFixture.plan(for: reserve))
            rosterCache[reserve.id] = HomeDebugMemberFixture.reserveTryoutRoster()
            memberResponseByEvent[reserve.id] = .invited
        }

        let paidMemberTeamID = HomeDebugMemberFixture.paidMemberTeamID
        if !teams.contains(where: { $0.id == paidMemberTeamID }) {
            teams.append(HomeDebugMemberFixture.paidMemberTeam)
        }
        ownerByTeam[paidMemberTeamID] = HomeDebugMemberFixture.organizerID
        membersByTeam[paidMemberTeamID] = HomeDebugMemberFixture.memberTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )
        if occurrencesByTeam[paidMemberTeamID] == nil {
            let paid = HomeDebugMemberFixture.lineupTryout()
            occurrencesByTeam[paidMemberTeamID] = [paid]
            plansByTeam[paidMemberTeamID] = [HomeDebugMemberFixture.plan(for: paid)]
            paymentMethodsByTeam[paidMemberTeamID] = []
            rosterCache[paid.id] = HomeDebugMemberFixture.lineupTryoutRoster(
                currentUserID: fixtureUserID,
                profileName: profileName
            )
            myEventStatus[paid.id] = .registered
            // Seeded only when nobody has split this exercise yet, so a tester
            // who rearranges the sides keeps his own work across a relaunch.
            if LineupStore.cached(eventID: paid.id) == nil {
                LineupStore.save(
                    HomeDebugMemberFixture.paidMemberPlan(
                        currentUserID: fixtureUserID,
                        profileName: profileName
                    ),
                    positions: LineupPositions(),
                    eventID: paid.id
                )
            }
        }

        // The third group is mine, so the organizer's side of every screen is
        // reachable without a backend: money tiles, payment review, reminders.
        let ownerTeamID = HomeDebugMemberFixture.ownerTeamID
        if !teams.contains(where: { $0.id == ownerTeamID }) {
            teams.append(HomeDebugMemberFixture.ownerTeam)
        }
        ownerByTeam[ownerTeamID] = fixtureUserID
        membersByTeam[ownerTeamID] = HomeDebugMemberFixture.ownerTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )

        // Its tryout on the upcoming shelf is «تجربة: من سجّل الضيف»: every way
        // of being registered by someone else, on a list I run. See
        // HomeDebugMemberFixture+GuestTryouts.swift. The player-cards exercise
        // and the past ones (man of the match, payment review) follow below.
        if occurrencesByTeam[ownerTeamID] == nil {
            let attribution = HomeDebugMemberFixture.guestAttributionTryout()
            occurrencesByTeam[ownerTeamID] = [attribution]
            plansByTeam[ownerTeamID] = [HomeDebugMemberFixture.plan(for: attribution)]
            paymentMethodsByTeam[ownerTeamID] = []
            rosterCache[attribution.id] = HomeDebugMemberFixture.guestAttributionRoster()
        }

        let awardExercise = HomeDebugMemberFixture.matchAwardOccurrence()
        if !(occurrencesByTeam[ownerTeamID] ?? []).contains(where: { $0.id == awardExercise.id }) {
            occurrencesByTeam[ownerTeamID, default: []].append(awardExercise)
            pastOccurrencesByTeam[ownerTeamID, default: []].append(awardExercise)
            let roster = HomeDebugMemberFixture.matchAwardRoster()
            rosterCache[awardExercise.id] = roster
            myEventStatus[awardExercise.id] = .registered
            if LineupStore.cached(eventID: awardExercise.id) == nil {
                LineupStore.save(LineupPlan(first: Array(roster.prefix(8).map(\.id)),
                                           second: Array(roster.suffix(8).map(\.id))),
                                 positions: LineupPositions(), eventID: awardExercise.id)
            }
        }

        for session in HomeDebugMemberFixture.oldAwardOccurrences()
            where !(occurrencesByTeam[ownerTeamID] ?? []).contains(where: { $0.id == session.id }) {
            occurrencesByTeam[ownerTeamID, default: []].append(session)
            pastOccurrencesByTeam[ownerTeamID, default: []].append(session)
            rosterCache[session.id] = HomeDebugMemberFixture.matchAwardRoster()
            myEventStatus[session.id] = .registered
        }

        let cardsExercise = HomeDebugMemberFixture.cardsOccurrence()
        if !(occurrencesByTeam[ownerTeamID] ?? []).contains(where: { $0.id == cardsExercise.id }) {
            occurrencesByTeam[ownerTeamID, default: []].append(cardsExercise)
            rosterCache[cardsExercise.id] = HomeDebugMemberFixture.cardsRoster()
            myEventStatus[cardsExercise.id] = .registered
        }

        let paymentReview = HomeDebugMemberFixture.paymentReviewPastOccurrence()
        if !(occurrencesByTeam[ownerTeamID] ?? []).contains(where: { $0.id == paymentReview.id }) {
            occurrencesByTeam[ownerTeamID, default: []].append(paymentReview)
            pastOccurrencesByTeam[ownerTeamID, default: []].append(paymentReview)
            rosterCache[paymentReview.id] = HomeDebugMemberFixture.paymentReviewPastRoster()
        }

        // The three groups above all play football. These carry the rest of
        // the sports, so Home actually shows what a volleyball or padel card
        // looks like — the sport is what picks the photograph.
        installFixtureSportGroup(
            HomeDebugMemberFixture.volleyTeam,
            fixtureUserID: fixtureUserID,
            occurrences: [
                (HomeDebugMemberFixture.volleyRatingTryout(), HomeDebugMemberFixture.volleyOpenRoster()),
                (HomeDebugMemberFixture.volleyPastOccurrence(), HomeDebugMemberFixture.volleyLeagueRoster())
            ]
        )
        installFixtureSportGroup(
            HomeDebugMemberFixture.basketTeam,
            fixtureUserID: fixtureUserID,
            occurrences: [
                (HomeDebugMemberFixture.reactionsTryout(), HomeDebugMemberFixture.basketRoster()),
                (HomeDebugMemberFixture.basketPastOccurrence(), HomeDebugMemberFixture.basketRoster())
            ]
        )
        installFixtureSportGroup(
            HomeDebugMemberFixture.padelTeam,
            fixtureUserID: fixtureUserID,
            occurrences: [
                // The upcoming one is where joining by approval is tried: the
                // padel group asks for it and has people waiting.
                (HomeDebugMemberFixture.joinRequestsTryout(), Array(HomeDebugMemberFixture.padelRoster().prefix(5))),
                (HomeDebugMemberFixture.padelPastOccurrence(), HomeDebugMemberFixture.padelRoster())
            ]
        )
        installJoinRequestsFixture()

        // One more member-side group, whose organizer switched guests off. The
        // tester cannot flip that switch in a group he does not run, so the
        // exercise arrives with it off: «تجربة: تسجيل بدون ضيوف».
        let guestsOffTeamID = HomeDebugMemberFixture.guestsOffTeamID
        if !teams.contains(where: { $0.id == guestsOffTeamID }) {
            teams.append(HomeDebugMemberFixture.guestsOffTeam)
        }
        ownerByTeam[guestsOffTeamID] = HomeDebugMemberFixture.organizerID
        membersByTeam[guestsOffTeamID] = HomeDebugMemberFixture.memberTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )
        if occurrencesByTeam[guestsOffTeamID] == nil {
            let guestsOff = HomeDebugMemberFixture.guestsOffTryout()
            occurrencesByTeam[guestsOffTeamID] = [guestsOff]
            plansByTeam[guestsOffTeamID] = [HomeDebugMemberFixture.plan(for: guestsOff)]
            paymentMethodsByTeam[guestsOffTeamID] = []
            rosterCache[guestsOff.id] = HomeDebugMemberFixture.registrationRoster(count: 6)
            myEventStatus[guestsOff.id] = nil
            memberResponseByEvent[guestsOff.id] = .invited
        }

        // Every fixture venue gets a pin in Riyadh, so the directions buttons
        // behave the way they do on a real exercise picked from the map.
        for teamID in occurrencesByTeam.keys where isDebugMemberFixtureTeam(teamID) {
            for index in occurrencesByTeam[teamID, default: []].indices
            where occurrencesByTeam[teamID]?[index].latitude == nil {
                let offset = Double(index) * 0.011
                occurrencesByTeam[teamID]?[index].latitude = 24.7743 - offset
                occurrencesByTeam[teamID]?[index].longitude = 46.7386 + offset
            }
        }

        // Last, once every fixture group exists: `-demoPush <kind>` names its
        // exercise and group from what was installed above.
        previewLaunchPushIfAsked()
    }

    /// One sport group and its exercises. Owned by the signed-in tester, so
    /// each is reachable from the organizer's side without another set of
    /// member-side scenarios to keep in step.
    private func installFixtureSportGroup(
        _ team: FeedTeam,
        fixtureUserID: UUID,
        occurrences: [(FeedOccurrence, [FeedMember])]
    ) {
        if !teams.contains(where: { $0.id == team.id }) {
            teams.append(team)
        }
        ownerByTeam[team.id] = fixtureUserID
        membersByTeam[team.id] = HomeDebugMemberFixture.ownerTeamMembers(
            currentUserID: fixtureUserID,
            profileName: profileName
        )
        guard occurrencesByTeam[team.id] == nil else { return }
        occurrencesByTeam[team.id] = occurrences.map(\.0)
        plansByTeam[team.id] = occurrences.map { HomeDebugMemberFixture.plan(for: $0.0) }
        paymentMethodsByTeam[team.id] = []
        for (occurrence, roster) in occurrences {
            rosterCache[occurrence.id] = roster
        }
    }

    /// A group the tester joined by one of the fixture's invite codes. Local
    /// like the rest, and here because the bookkeeping it touches is private.
    func installFixtureJoinedGroup(_ team: FeedTeam, ownerID: UUID, members: [FeedTeamMember]) {
        guard HomeDebugMemberFixture.isEnabled else { return }
        debugLocalTeamIDs.insert(team.id)
        if !teams.contains(where: { $0.id == team.id }) {
            teams.append(team)
        }
        ownerByTeam[team.id] = ownerID
        membersByTeam[team.id] = members
        if occurrencesByTeam[team.id] == nil {
            occurrencesByTeam[team.id] = []
            plansByTeam[team.id] = []
            paymentMethodsByTeam[team.id] = []
        }
    }
    static func communityFixture() -> HomeStore {
        let store = HomeStore()
        store.sessionArt = SessionArt(defaults: nil)
        store.currentUserID = HomeDebugMemberFixture.memberFallbackID
        store.profileName = "حساب التجربة"
        store.playerPosition = "وسط"
        store.installCommunityScheduleFixture()
        store.selectedTeamID = CommunityScheduleFixture.id(1)
        store.hasAuthoritativeUpcomingSnapshot = true
        return store
    }

    /// Exercises the real store mutation path with isolated local fixtures.
    /// Launched explicitly for simulator QA; failures become a machine-readable
    /// report, not a production assertion or a silent test-only success path.
    static func checkCommunityScenarios() async throws -> [String] {
        let store = communityFixture()
        var passed: [String] = []
        func check(_ condition: Bool, _ title: String) throws {
            guard condition else { throw NSError(domain: "CommunityChecks", code: 1,
                userInfo: [NSLocalizedDescriptionKey: title]) }
            passed.append(title)
        }
        var initialPlan = PlanDraft()
        initialPlan.name = "مجموعة جديدة للاختبار"
        initialPlan.scheduleKind = .oneOff
        initialPlan.locationName = "ملعب أول موعد"
        var firstDraft = TeamDraft()
        firstDraft.teamName = initialPlan.name
        firstDraft.teamSymbol = "figure.pickleball"
        firstDraft.plans = [initialPlan]
        guard case .newTeam(let firstTeam) = try await store.createTeam(from: firstDraft) else {
            throw NSError(domain: "CommunityChecks", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "first creation makes a new group"])
        }
        try check(store.occurrencesByTeam[firstTeam.id]?.count == 1, "first creation includes its first date")
        try check(store.members(for: firstTeam.id).count == 1, "first creation keeps group membership separate")
        let teamID = CommunityScheduleFixture.id(1)
        let idleID = CommunityScheduleFixture.id(2)
        let memberID = CommunityScheduleFixture.id(3)
        try check(store.members(for: teamID).count == 300, "300 shared members")
        let original = store.occurrencesByTeam[teamID]!
        let first = original[0]
        let full = original[1]
        try check(abs(first.startAt.timeIntervalSince(full.startAt)) < 1, "simultaneous sessions")
        try check(store.registeredCount(for: first) == 6 && store.registeredCount(for: full) == 8, "independent open/full rosters")
        let originalHomeIDs = store.homeScheduleOccurrences().compactMap { store.teamID(for: $0) }
        try check(Set(originalHomeIDs).count == originalHomeIDs.count, "Home has one representative per workspace")
        try check(store.scheduleOccurrences(for: teamID).count == 4, "all four future dates stay inside their workspace")
        try check(store.preferredScheduleOccurrence(for: teamID)?.id == first.id, "entry prefers the date already registered in")
        let wornPadel = store.scheduleOccurrences(for: teamID).map { store.scheduleArt(for: $0) }
        try check(zip(wornPadel, wornPadel.dropFirst()).allSatisfy { $0 != $1 },
                  "neighbouring dates never wear the same picture")
        try check(Set(wornPadel).isSubset(of: SportArtLibrary.photos(forSport: "padel")),
                  "a date wears only its own sport's pictures")
        try checkSessionArt(check)
        try checkCardPhoto(check)
        let selectionStore = communityFixture()
        let later = original[2]
        selectionStore.myEventStatus[first.id] = nil
        selectionStore.myEventStatus[later.id] = .registered
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == later.id,
                  "registered date wins over an earlier available date")
        selectionStore.myEventStatus[later.id] = .awaitingPayment
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == later.id,
                  "unpaid held seat remains the preferred date")
        selectionStore.myEventStatus[later.id] = nil
        selectionStore.memberResponseByEvent[first.id] = .declined
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == later.id,
                  "entry skips declined and full dates for an available seat")
        selectionStore.occurrencesByTeam[teamID]?[2].registrationLocked = true
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == original[3].id,
                  "entry skips a date with registration locked")
        selectionStore.occurrencesByTeam[teamID]?[2].registrationLocked = false
        selectionStore.occurrencesByTeam[teamID]?[2].isCancelled = true
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == original[3].id,
                  "cancelled date never outranks an available date")
        try check(selectionStore.scheduleOccurrences(for: teamID).contains { $0.id == later.id },
                  "cancelled upcoming date stays accessible without another Home card")
        selectionStore.occurrencesByTeam[teamID]?[2].isCancelled = false
        selectionStore.rosterLoadFailedEventIDs.insert(later.id)
        try check(selectionStore.preferredScheduleOccurrence(for: teamID)?.id == original[3].id,
                  "failed roster load is never treated as available")
        var overdue = original.last!
        overdue.requiresPaymentAction = true
        selectionStore.occurrencesByTeam[idleID] = [overdue]
        selectionStore.occurrencesByTeam[teamID]?.removeAll { $0.id == overdue.id }
        selectionStore.pastOccurrencesByTeam[teamID]?.removeAll { $0.id == overdue.id }
        selectionStore.pastOccurrencesByTeam[idleID] = [overdue]
        try check(selectionStore.scheduleOccurrences(for: idleID).map(\.id) == [overdue.id],
                  "overdue contribution stays reachable inside its workspace")
        try check(selectionStore.homeScheduleOccurrences().filter { selectionStore.teamID(for: $0) == idleID }.count == 1,
                  "overdue date does not duplicate an empty workspace card")

        try check(store.teamsWithoutUpcomingOccurrences().map(\.id).contains(idleID), "expired-only workspace remains reachable")
        try check(!store.isOwner(ofTeamID: memberID), "member empty state has no owner permission")
        var draft = store.newSessionDraft(for: teamID)
        draft.locationName = "ملعب اختبار الإضافة"
        draft.capacity = 8
        let originalArtwork = store.scheduleArt(for: first)
        let savedMethods = draft.paymentMethods
        try check(!savedMethods.isEmpty, "saved payment methods preselected")
        // Deliberately focus another group before saving: explicit context wins.
        store.focusTeam(id: memberID)
        let created = try await store.addSession(draft, in: teamID)!
        try check(store.teamID(for: created) == teamID, "creation uses captured workspace")
        try check(store.scheduleArt(for: first) == originalArtwork, "adding an earlier date preserves existing artwork")
        try check(store.homeScheduleOccurrences().compactMap { store.teamID(for: $0) }.filter { $0 == teamID }.count == 1,
                  "adding a date does not duplicate Home")
        try check(store.scheduleOccurrences(for: teamID).contains { $0.id == created.id },
                  "newly created date is selectable in the same workspace")

        try check(store.registeredCount(for: first) == 6 && store.registeredCount(for: full) == 8, "creating another date preserves existing rosters")
        try check(store.members(for: teamID).count == 300 && store.registeredCount(for: created) == 1, "members are retained without auto-enrollment")
        var emptyDraft = store.newSessionDraft(for: idleID)
        emptyDraft.locationName = "ملعب العودة"
        _ = try await store.addSession(emptyDraft, in: idleID)
        try check(!store.teamsWithoutUpcomingOccurrences().map(\.id).contains(idleID), "new date replaces idle card")
        var forbidden = store.newSessionDraft(for: memberID)
        forbidden.locationName = "ملعب"
        do {
            _ = try await store.addSession(forbidden, in: memberID)
            try check(false, "member creation must fail")
        } catch { try check((store.occurrencesByTeam[memberID] ?? []).allSatisfy { $0.isPast() }, "member cannot add a date") }
        var past = draft
        past.oneOffDate = .now.addingTimeInterval(-86400)
        try check(past.newSessionValidationError() != nil, "past start rejected")
        let future = Date.now.addingTimeInterval(7 * 86400)
        try check(store.teamsWithoutUpcomingOccurrences(at: future).contains { $0.id == teamID }, "last expiry exposes idle card")
        try check(store.preferredScheduleOccurrence(for: teamID, at: future) == nil,
                  "last expiry leaves the workspace without a dated representative")
        let football = store.occurrencesByTeam[CommunityScheduleFixture.id(4)]!.first!
        let player = store.roster(for: football).first { $0.userId == CommunityScheduleFixture.id(1001) }!
        store.focusTeam(for: football)
        let baseline = try await store.playerRating(for: player)
        if case .saved(let revised) = try await store.submitPlayerRating(CommunityScheduleFixture.scores(100), for: player) {
            try check(revised.change?.delta == (revised.averageOverall! - baseline.averageOverall!), "rating edit changes aggregate indicator")
            if case .saved(let again) = try await store.submitPlayerRating(CommunityScheduleFixture.scores(100), for: player) {
                try check(again.change == revised.change, "identical rating preserves change and date")
            }
        }
        return passed
    }

    /// Football dates in two groups, one of them weekly, through the store.
    private static func checkSessionArt(_ check: (Bool, String) throws -> Void) throws {
        let suite = "session-art-checks"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let weekly = CommunityScheduleFixture.id(900), week = 7 * 86_400.0
        func date(_ number: Int, day: Double, template: UUID? = nil) -> FeedOccurrence {
            FeedOccurrence(id: CommunityScheduleFixture.id(910 + number), title: "كورة \(number)",
                           startAt: .now.addingTimeInterval(day * 86_400), locationName: "ملعب", capacity: 14,
                           price: 0, isCancelled: false, artIndex: 0, isRecurring: template != nil,
                           templateId: template, publishedAt: .now)
        }
        func open(_ dates: [FeedOccurrence]) -> (HomeStore, [String]) {
            let store = communityFixture()
            store.sessionArt = SessionArt(defaults: UserDefaults(suiteName: suite))
            store.occurrencesByTeam[CommunityScheduleFixture.id(4)] = dates
            return (store, dates.map { store.scheduleArt(for: $0) })
        }
        let sunday = date(1, day: 1, template: weekly), monday = date(2, day: 2), tuesday = date(3, day: 3)
        let (_, first) = open([sunday, monday, tuesday])
        try check(Set(first).count == 3, "three football dates in one week wear three pictures")
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        try check(open([sunday, monday, tuesday]).1 == first, "a date keeps its picture when the app opens again")
        try check(open([tuesday]).1 == [first[2]], "a date keeps its picture when the ones before it are over")
        try check(open([date(9, day: 0.5), sunday, monday, tuesday]).1.suffix(3) == first[...],
                  "a new earlier date changes nobody's picture")
        for number in 0..<20 {
            var next = date(20 + number, day: 1, template: weekly)
            next = FeedOccurrence(id: next.id, title: next.title, startAt: sunday.startAt.addingTimeInterval(week),
                                  locationName: next.locationName, capacity: 14, price: 0, isCancelled: false,
                                  artIndex: 0, isRecurring: true, templateId: weekly, publishedAt: .now)
            guard open([next]).1 != [first[0]] else {
                return try check(false, "next week's date of an exercise wears another picture")
            }
        }
        try check(true, "next week's date of an exercise wears another picture")
    }

    private func installCommunityScheduleFixture() {
        guard let uid = currentUserID else { return }
        let titles = ["مجتمع البادل", "بادل بلا موعد", "بادل الأصدقاء", "كورة وتقييمات"]
        for index in 1...4 {
            let teamID = CommunityScheduleFixture.id(index)
            let owner = index == 3 ? HomeDebugMemberFixture.organizerID : uid
            let count = index == 1 ? 300 : index == 4 ? 30 : 60
            let football = index == 4
            let team = FeedTeam(id: teamID, name: titles[index - 1],
                                symbol: football ? "figure.soccer" : "figure.pickleball",
                                sport: football ? "soccer" : "padel", avatarData: nil,
                                memberCount: count, inviteCode: "DEMO-\(index)")
            if !teams.contains(where: { $0.id == teamID }) { teams.append(team) }
            ownerByTeam[teamID] = owner
            let members = CommunityScheduleFixture.members(count: count, ownerID: owner,
                                                           currentUserID: uid, football: football)
            membersByTeam[teamID] = members
            guard occurrencesByTeam[teamID] == nil else { continue }
            if football {
                for (offset, score) in [(1, 82), (2, 52), (3, 70)] {
                    HomeDebugMemberFixture.submittedRatings[CommunityScheduleFixture.id(1000 + offset)] = CommunityScheduleFixture.scores(score)
                }
                debugRatingChanges[CommunityScheduleFixture.id(1001)] = PlayerRatingChange(
                    previousOverall: 70, currentOverall: 74, changedAt: .now.addingTimeInterval(-86400))
                debugRatingChanges[CommunityScheduleFixture.id(1002)] = PlayerRatingChange(
                    previousOverall: 68, currentOverall: 64, changedAt: .now.addingTimeInterval(-172800))
            }
            let cash = PaymentMethodRecord(id: CommunityScheduleFixture.id(100 + index),
                                           workspaceId: teamID, provider: .cash,
                                           mobileNumber: nil, iban: nil, accountNumber: nil,
                                           createdAt: .now, updatedAt: .now)
            paymentMethodsByTeam[teamID] = [cash]
            occurrencesByTeam[teamID] = []
            pastOccurrencesByTeam[teamID] = []
            let offsets: [Double] = index == 1 ? [3, 3, 6, 24, -30] : index == 4 ? [5] : [-30]
            for (slot, hours) in offsets.enumerated() {
                let event = FeedOccurrence(
                    id: CommunityScheduleFixture.id(200 + index * 10 + slot),
                    title: team.name, startAt: Date.now.addingTimeInterval(hours * 3600),
                    endAt: Date.now.addingTimeInterval((hours + 1.5) * 3600),
                    locationName: football ? "ملعب الرواد" : "نادي البادل · ملعب \(slot + 1)",
                    capacity: football ? 16 : 8, price: 0, isCancelled: false, artIndex: index,
                    isRecurring: false, paymentMethodIds: [cash.id], publishedAt: .now)
                let number = football ? 16 : (slot == 1 ? 8 : slot == 3 ? 3 : 6)
                let roster = members.dropFirst(slot * 3).prefix(number).map {
                    FeedMember(id: UUID(), name: $0.displayName, status: .registered,
                               userId: $0.id, joinedAt: .now, position: $0.position)
                }
                occurrencesByTeam[teamID, default: []].append(event)
                if event.isPast() { pastOccurrencesByTeam[teamID, default: []].append(event) }
                plansByTeam[teamID, default: []].append(HomeDebugMemberFixture.plan(for: event))
                rosterCache[event.id] = roster
                if roster.contains(where: { $0.userId == uid }) { myEventStatus[event.id] = .registered }
            }
        }
    }

    private func addDebugSession(_ plan: PlanDraft, teamID: UUID) throws -> FeedOccurrence? {
        let calendar = Calendar.current
        let start = plan.scheduleKind == .oneOff
            ? combine(day: plan.oneOffDate, time: plan.startTime, cal: calendar)
            : nextWeekday(plan.weekdays.sorted().first ?? 1, at: plan.startTime, onOrAfter: .now, cal: calendar)
        var end = combine(day: start, time: plan.endTime, cal: calendar)
        if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? start.addingTimeInterval(5400) }
        let methods = plan.paymentMethods.map { draft in
            PaymentMethodRecord(id: UUID(), workspaceId: teamID, provider: draft.provider,
                                mobileNumber: draft.normalizedMobileNumber, iban: draft.normalizedIBAN,
                                accountNumber: draft.normalizedAccountNumber, createdAt: .now, updatedAt: .now)
        }
        paymentMethodsByTeam[teamID, default: []].append(contentsOf: methods)
        let event = FeedOccurrence(id: UUID(), title: plan.name, startAt: start, endAt: end,
                                   locationName: plan.locationName, capacity: plan.capacity,
                                   price: plan.pricePerPerson, isCancelled: false, artIndex: 0,
                                   latitude: plan.latitude, longitude: plan.longitude,
                                   isRecurring: plan.scheduleKind == .recurring,
                                   paymentMethodIds: methods.map(\.id), publishedAt: .now,
                                   capacityPolicy: plan.capacityPolicy)
        occurrencesByTeam[teamID, default: []].append(event)
        plansByTeam[teamID, default: []].append(HomeDebugMemberFixture.plan(for: event))
        if let uid = currentUserID {
            rosterCache[event.id] = [FeedMember(id: UUID(), name: profileName,
                                               status: event.price > 0 ? .awaitingPayment : .registered,
                                               userId: uid, joinedAt: .now, position: playerPosition)]
            myEventStatus[event.id] = event.price > 0 ? .awaitingPayment : .registered
        }
        return event
    }
    #endif

    // MARK: Bootstrap / loads
    func bootstrap(initialWorkspaceID: UUID?) async {
        guard !isPreview else { return }
        isLoading = true
        defer { isLoading = false }
        #if DEBUG
        if CommunityScheduleFixture.isEnabled {
            currentUserID = HomeDebugMemberFixture.memberFallbackID
            profileName = "حساب التجربة"
            playerPosition = "وسط"
            if ProcessInfo.processInfo.arguments.contains("-runCommunityChecks") {
                let report: String
                do { report = "PASS\n" + (try await Self.checkCommunityScenarios()).joined(separator: "\n") }
                catch { report = "FAIL: \(error.localizedDescription)" }
                try? report.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("community-checks.txt"), atomically: true, encoding: .utf8)
            }
            installCommunityScheduleFixture()
            selectedTeamID = CommunityScheduleFixture.id(1)
            onSelectWorkspace?(selectedTeamID)
            hasAuthoritativeUpcomingSnapshot = true
            return
        }
        #endif
        await loadProfile()          // also captures currentUserID
        await loadWorkspaces(preferred: initialWorkspaceID)
        // Not waited for: Home is ready without it.
        Task { await fillEmptyPhoto() }
    }

    func loadProfile() async {
        guard !isPreview else { return }
        // The auth session is the source of identity even if the optional
        // profile row cannot be fetched. Participation matching must never run
        // with a nil user id and mistake an outage for "not registered".
        currentUserID = try? await AuthService.shared.getCurrentUserID()
        guard currentUserID != nil else { return }
        if let profile = (try? await AuthService.shared.getCurrentUserProfile()) ?? nil {
            currentUserID = profile.userId
            profileName = profile.name
            playerPosition = profile.position
            stcPayNumber = profile.stcPayNumber
            readPhoto(from: profile)
            hasReadProfile = true
            await reconcileHometown(server: profile.hometown, user: profile.userId)
        }
        if let sports = try? await RatingService.shared.mySports() { mySports = sports }
    }

    /// Full refresh — workspace list + the selected team's events / members /
    /// rosters. Used by pull-to-refresh, foreground return, and after mutations.
    func refresh() async {
        guard !isPreview, !isDebugMemberFixtureTeam(selectedTeamID) else { return }
        if currentUserID == nil {
            await loadProfile()
            Task { await fillEmptyPhoto() }
        } else {
            await uploadHometown()
        }
        await loadWorkspaces(preferred: selectedTeamID)
    }

    func loadWorkspaces(preferred: UUID?) async {
        guard !isPreview else { return }
        // Keep a pending system Live Activity untouched while this refresh is
        // incomplete. Success below flips this back only after metadata and
        // every participation roster form one coherent snapshot.
        hasAuthoritativeUpcomingSnapshot = false
        do {
            let records = try await WorkspaceService.shared.getMyWorkspaces()
            // Read before `teams` is replaced. A record can come back with no
            // member count, and mapping that straight through blanks the number
            // every group is already showing — which is what the fallback on
            // `mapTeam` exists to stop, and what the update path opposite
            // already does with its own prior count.
            let priorCounts = Dictionary(
                uniqueKeysWithValues: teams.map { ($0.id, $0.memberCount) }
            )
            teams = records.map { mapTeam($0, fallbackMemberCount: priorCounts[$0.id]) }
            ownerByTeam = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.ownerId) })
            applyJoinState(from: records)
            #if DEBUG
            installDebugMemberFixtureIfNeeded()
            #endif
            #if DEBUG
            if HomeDebugMemberFixture.isEnabled,
               teams.contains(where: { isDebugMemberFixtureTeam($0.id) }) {
                // The flag was passed to test the fixture, so open on it rather
                // than on whichever real workspace happens to sort first.
                selectedTeamID = HomeDebugMemberFixture.launchTeamID
                onSelectWorkspace?(HomeDebugMemberFixture.launchTeamID)
                hasAuthoritativeUpcomingSnapshot = true
                return
            }
            #endif
            if let pref = preferred, teams.contains(where: { $0.id == pref }) {
                selectedTeamID = pref
            } else if let first = teams.first {
                selectedTeamID = first.id
                onSelectWorkspace?(first.id)
            } else {
                onSelectWorkspace?(nil)
            }
            if teams.isEmpty {
                hasAuthoritativeUpcomingSnapshot = true
            } else {
                await loadAllTeamsData()
            }
        } catch {
            #if DEBUG
            // The local member journey remains testable when the development
            // backend is unavailable; no fixture operation depends on it.
            installDebugMemberFixtureIfNeeded()
            if HomeDebugMemberFixture.isEnabled,
               teams.contains(where: { $0.id == HomeDebugMemberFixture.teamID }) {
                selectedTeamID = HomeDebugMemberFixture.launchTeamID
                onSelectWorkspace?(HomeDebugMemberFixture.launchTeamID)
            } else if let preferred,
               teams.contains(where: { $0.id == preferred }) {
                selectedTeamID = preferred
            } else if teams.count == 1,
                      let fixture = teams.first,
                      isDebugMemberFixtureTeam(fixture.id) {
                selectedTeamID = fixture.id
                onSelectWorkspace?(fixture.id)
            }
            #endif
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
    }

    /// Home shows every group at once, so every group's data has to be here.
    /// Sequential rather than a task group: each pass already fans out over its
    /// own events, and a handful of groups times a dozen requests each is a
    /// burst worth spreading out.
    /// Home in one request.
    ///
    /// The shelf spans every workspace, so asking each one in turn made a
    /// launch cost a round trip per group, plus a roster for every card, run in
    /// sequence. get_my_feed answers all of it at once, and the rows arrive in
    /// the shapes the existing mapping already reads.
    ///
    /// loadTeamData stays for the single workspace refresh after a write.
    func loadAllTeamsData() async {
        guard let feed = try? await EventService.shared.getMyFeed() else {
            // One failed request must not leave Home blank when the per
            // workspace path can still answer.
            var loadedEveryTeam = true
            for team in teams {
                if !(await loadTeamDataSnapshot(team.id)) {
                    loadedEveryTeam = false
                }
            }
            if loadedEveryTeam {
                hasAuthoritativeUpcomingSnapshot = true
            }
            return
        }

        for event in feed.events { eventRecordsByID[event.id] = event }

        // EventRecord.workspaceId is optional, so an event from before
        // workspaces existed groups under nothing rather than crashing the shelf.
        let eventsByTeam = Dictionary(
            grouping: feed.events.filter { $0.workspaceId != nil },
            by: { $0.workspaceId! }
        )
        for team in teams {
            let events = eventsByTeam[team.id] ?? []
            occurrencesByTeam[team.id] = events.map(mapOccurrence)
            plansByTeam[team.id] = events.map(synthesizePlan)
            for event in events {
                memberResponseByEvent[event.id] =
                    event.myResponseStatus.flatMap(FeedMemberResponse.init(rawValue:))
            }
        }

        // The rows are ParticipantRecords, so the existing mapping applies
        // unchanged. An exercise whose roster emptied still has to be applied,
        // or its card keeps the count it had at the last launch.
        var rostersByEvent: [UUID: [ParticipantRecord]] = [:]
        for event in feed.events { rostersByEvent[event.id] = [] }
        for row in feed.participants { rostersByEvent[row.eventId, default: []].append(row.participant) }
        for (eventId, parts) in rostersByEvent { applyParticipants(parts, to: eventId) }

        for event in feed.events { memberResponseRecordsByEvent[event.id] = nil }
        var responsesByEvent: [UUID: [EventMemberResponseRecord]] = [:]
        for row in feed.responses { responsesByEvent[row.eventId, default: []].append(row.response) }
        for (eventId, responses) in responsesByEvent {
            memberResponseRecordsByEvent[eventId] = responses
        }
        hasAuthoritativeUpcomingSnapshot = true
    }

    /// Lazily loads one bounded history page for each workspace currently on
    /// Home. This path intentionally maps event metadata only: compact history
    /// cards do not need rosters, invitation responses, plans, or payment
    /// catalogs, and those can be fetched by the detail screen if it is opened.
    ///
    /// A failed workspace remains eligible for a later retry. Successful
    /// workspaces (including an empty result) are cached independently, and a
    /// failure here never clears or reports through the upcoming feed.
    func loadPastOccurrencesIfNeeded(
        force: Bool = false,
        limitPerTeam: Int = 60
    ) async {
        if isLoadingPastOccurrences || isLoadingMorePastOccurrences {
            // A team may join while another SwiftUI task owns the request.
            // Wait in this newer caller, then recompute targets here. Running
            // the retry from the old task is unsafe because `.task(id:)` has
            // already cancelled that task when the team-id key changed.
            while isLoadingPastOccurrences || isLoadingMorePastOccurrences {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            await loadPastOccurrencesIfNeeded(
                force: force,
                limitPerTeam: limitPerTeam
            )
            return
        }

        let activeTeamIDs = teams.map(\.id)
        let targets = activeTeamIDs.filter {
            force || !loadedPastTeamIDs.contains($0)
        }
        guard !targets.isEmpty else { return }

        let pageLimit = min(max(limitPerTeam, 1), 120)
        isLoadingPastOccurrences = true
        pastOccurrencesError = nil
        pastLoadMoreError = nil

        // All first-page requests in this pass observe the same instant. Each
        // workspace commits that boundary only with a successful page, so a
        // failed forced refresh keeps its old cache and compatible cursor.
        let refreshBoundary = Date.now
        var failedCount = 0

        for teamID in targets {
            // Preview and the opt-in local fixture have no matching backend
            // workspaces. Preserve any seeded history and count an empty cache
            // as a successful load instead of attempting an RPC that must fail.
            if isPreview || isDebugMemberFixtureTeam(teamID) {
                var byID: [UUID: FeedOccurrence] = [:]
                for occurrence in pastOccurrencesByTeam[teamID] ?? [] {
                    byID[occurrence.id] = occurrence
                }
                for occurrence in occurrencesByTeam[teamID] ?? []
                    where occurrence.isPast(relativeTo: refreshBoundary) {
                    byID[occurrence.id] = occurrence
                }
                pastOccurrencesByTeam[teamID] = byID.values.sorted {
                    $0.startAt > $1.startAt
                }
                pastBoundaryByTeam[teamID] = refreshBoundary
                pastOffsetByTeam[teamID] = byID.count
                exhaustedPastTeamIDs.insert(teamID)
                loadedPastTeamIDs.insert(teamID)
                continue
            }

            do {
                let records = try await EventService.shared.getWorkspacePastEvents(
                    workspaceId: teamID,
                    before: refreshBoundary,
                    limit: pageLimit,
                    offset: 0
                )
                for record in records { eventRecordsByID[record.id] = record }

                var byID: [UUID: FeedOccurrence] = [:]
                for occurrence in records.map(mapOccurrence) {
                    byID[occurrence.id] = occurrence
                }
                pastOccurrencesByTeam[teamID] = byID.values.sorted {
                    $0.startAt > $1.startAt
                }
                pastBoundaryByTeam[teamID] = refreshBoundary
                pastOffsetByTeam[teamID] = records.count
                if records.count < pageLimit {
                    exhaustedPastTeamIDs.insert(teamID)
                } else {
                    exhaustedPastTeamIDs.remove(teamID)
                }
                loadedPastTeamIDs.insert(teamID)
            } catch {
                // Keep a previously cached page on forced refresh and leave a
                // first-time failure unloaded so the next presentation retries.
                failedCount += 1
            }
        }

        if failedCount > 0 {
            pastOccurrencesError = failedCount == targets.count
                ? String(localized: "تعذر تحميل التمارين الماضية الآن. حاول مرة أخرى.")
                : String(localized: "تعذر تحديث بعض التمارين الماضية.")
        }

        isLoadingPastOccurrences = false
    }

    /// Appends the next archive page for every active workspace that still has
    /// history. Cursors advance by raw server rows (not the deduplicated UI
    /// count), and every request retains the boundary of its successful first
    /// page so newly-finished exercises cannot shift later offsets.
    func loadMorePastOccurrences(limitPerTeam: Int = 60) async {
        if isLoadingPastOccurrences || isLoadingMorePastOccurrences {
            while isLoadingPastOccurrences || isLoadingMorePastOccurrences {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            await loadMorePastOccurrences(limitPerTeam: limitPerTeam)
            return
        }

        let targets = teams.map(\.id).filter {
            loadedPastTeamIDs.contains($0)
                && !exhaustedPastTeamIDs.contains($0)
        }
        guard !targets.isEmpty else { return }

        let pageLimit = min(max(limitPerTeam, 1), 120)
        isLoadingMorePastOccurrences = true
        pastLoadMoreError = nil

        var failedCount = 0
        for teamID in targets {
            guard let boundary = pastBoundaryByTeam[teamID] else {
                // Do not mix an old offset with a newly-invented boundary.
                // A forced/initial first-page load will repair this state.
                failedCount += 1
                continue
            }

            let offset = pastOffsetByTeam[teamID] ?? 0
            do {
                let records = try await EventService.shared.getWorkspacePastEvents(
                    workspaceId: teamID,
                    before: boundary,
                    limit: pageLimit,
                    offset: offset
                )
                for record in records { eventRecordsByID[record.id] = record }

                var byID: [UUID: FeedOccurrence] = [:]
                for occurrence in pastOccurrencesByTeam[teamID] ?? [] {
                    byID[occurrence.id] = occurrence
                }
                for occurrence in records.map(mapOccurrence) {
                    byID[occurrence.id] = occurrence
                }
                pastOccurrencesByTeam[teamID] = byID.values.sorted {
                    $0.startAt > $1.startAt
                }
                pastOffsetByTeam[teamID] = offset + records.count
                if records.count < pageLimit {
                    exhaustedPastTeamIDs.insert(teamID)
                }
            } catch {
                // Cache, boundary, cursor, and exhausted state remain untouched
                // so the exact page can be retried without losing stale data.
                failedCount += 1
            }
        }

        if failedCount > 0 {
            pastLoadMoreError = failedCount == targets.count
                ? String(localized: "تعذر تحميل المزيد من التمارين الماضية الآن. حاول مرة أخرى.")
                : String(localized: "تعذر تحميل المزيد لبعض التمارين الماضية.")
        }


        isLoadingMorePastOccurrences = false
    }

    /// Loads the selected workspace's data. Kept for the callers that mutate
    /// the current group and want only it refreshed.
    func loadSelectedTeamData() async {
        await loadTeamData(selectedTeamID)
    }

    /// Loads one workspace's events, members, synthesized plans, and
    /// participant rosters for the events shown on Home.
    /// The group's member list and its payment destinations, and nothing else.
    ///
    /// Home's launch is one request now, and it carries occurrences and rosters
    /// rather than a member list per group. The exercise details page is the
    /// only screen that reads these two, so it asks for them when it opens
    /// instead of making every launch pay for them. Before this ran, that page
    /// showed «تعذر تحميل قائمة الأعضاء» on a group whose members had simply
    /// never been fetched.
    ///
    /// loadTeamData still loads the same two as part of a full refresh; this is
    /// the subset, so opening the page does not re-read every roster behind it.
    func loadGroupDetails(_ id: UUID) async {
        guard !isPreview, !isDebugMemberFixtureTeam(id) else { return }

        if currentUserID.map({ ownerByTeam[id] == $0 }) ?? false {
            if let methods = try? await ManualPaymentService.shared.getMyWorkspaceMethods(workspaceId: id) {
                paymentMethodsByTeam[id] = methods
            }
        } else {
            // Destination details are intentionally member-gated through the
            // event RPC; members never receive the organizer's whole catalog.
            paymentMethodsByTeam[id] = []
        }

        if let detail = try? await WorkspaceService.shared.getWorkspace(id: id) {
            membersByTeam[id] = detail.members.map(mapMember)
            applyJoinState(from: [detail.workspace])
        }
        // The people waiting belong on the same page as the members.
        await reloadJoinRequestsIfExpected(id)
    }

    func loadTeamData(_ id: UUID) async {
        _ = await loadTeamDataSnapshot(id)
    }

    /// Returns whether event metadata and every participation roster needed by
    /// the Live Activity candidate were loaded successfully.
    private func loadTeamDataSnapshot(_ id: UUID) async -> Bool {
        guard !isPreview, !isDebugMemberFixtureTeam(id) else { return true }
        let isOwner = currentUserID.map { ownerByTeam[id] == $0 } ?? false

        if isOwner {
            if let methods = try? await ManualPaymentService.shared.getMyWorkspaceMethods(workspaceId: id) {
                paymentMethodsByTeam[id] = methods
            }
        } else {
            // Destination details are intentionally member-gated through the
            // event RPC; members never receive the organizer's whole catalog.
            paymentMethodsByTeam[id] = []
        }

        // A refresh is best-effort. Keep the last authoritative feed if this
        // read fails; replacing it with an empty array makes a saved exercise
        // and all its plans appear deleted during a transient outage.
        guard let events = try? await EventService.shared.getWorkspaceEvents(workspaceId: id) else {
            return false
        }
        for event in events { eventRecordsByID[event.id] = event }
        occurrencesByTeam[id] = events.map(mapOccurrence)
        for event in events {
            if let response = event.myResponseStatus.flatMap(FeedMemberResponse.init(rawValue:)) {
                memberResponseByEvent[event.id] = response
            } else {
                memberResponseByEvent[event.id] = nil
            }
        }
        plansByTeam[id] = events.map(synthesizePlan)

        if let detail = try? await WorkspaceService.shared.getWorkspace(id: id) {
            membersByTeam[id] = detail.members.map(mapMember)
            applyJoinState(from: [detail.workspace])
        }
        await reloadJoinRequestsIfExpected(id)

        // Home is an unbounded horizontal shelf, so every card needs an
        // authoritative roster and participation state before it is shown.
        let visible = events
        var loadedEveryRoster = true
        await withTaskGroup(of: (UUID, [ParticipantRecord]?).self) { group in
            for ev in visible {
                group.addTask {
                    do {
                        return (ev.id, try await EventService.shared.getEventParticipants(eventId: ev.id))
                    } catch {
                        return (ev.id, nil)
                    }
                }
            }
            for await (eventId, parts) in group {
                if let parts {
                    applyParticipants(parts, to: eventId)
                } else {
                    loadedEveryRoster = false
                    if rosterCache[eventId] == nil {
                        rosterLoadFailedEventIDs.insert(eventId)
                    }
                }
            }
        }

        // Apology reasons are private organizer data. Clear any prior values
        // first, then call the owner-only RPC solely for the visible cards.
        for event in events { memberResponseRecordsByEvent[event.id] = nil }
        if isOwner {
            await withTaskGroup(of: (UUID, [EventMemberResponseRecord]).self) { group in
                for event in visible {
                    group.addTask {
                        let responses = (try? await EventService.shared.getEventMemberResponses(eventId: event.id)) ?? []
                        return (event.id, responses)
                    }
                }
                for await (eventId, responses) in group {
                    memberResponseRecordsByEvent[eventId] = responses
                }
            }
        }
        return loadedEveryRoster
    }

    func reloadRoster(_ eventId: UUID) async {
        guard !isPreview, !isDebugMemberFixtureEvent(eventId) else { return }
        do {
            let parts = try await EventService.shared.getEventParticipants(eventId: eventId)
            applyParticipants(parts, to: eventId)
            await reloadRegistrationRequests(eventId)
        } catch {
            // A transient fetch failure must not turn a registered member into
            // an apparently available one. Keep the last known roster/status.
            if rosterCache[eventId] == nil {
                rosterLoadFailedEventIDs.insert(eventId)
            }
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
    }

    /// Refreshes event-level state that can change while the detail screen is
    /// open (for example, an organizer requesting the contribution). Roster
    /// refreshes alone cannot observe columns on `events`.
    func reloadOccurrence(_ eventId: UUID) async {
        guard !isPreview, !isDebugMemberFixtureEvent(eventId) else { return }
        do {
            let event = try await EventService.shared.getEventById(eventId)
            eventRecordsByID[event.id] = event
            guard let workspaceID = event.workspaceId else { return }
            var mapped = mapOccurrence(event)
            if let index = occurrencesByTeam[workspaceID]?.firstIndex(where: { $0.id == eventId }) {
                // get_event_by_id returns the event row, while the workspace
                // feed adds this caller-specific debt flag. An event-level
                // refresh must not erase the flag and make the only payment
                // door disappear behind an open detail screen.
                mapped.requiresPaymentAction = occurrencesByTeam[workspaceID]?[index]
                    .requiresPaymentAction ?? false
                occurrencesByTeam[workspaceID]?[index] = mapped
            } else if let index = pastOccurrencesByTeam[workspaceID]?.firstIndex(where: { $0.id == eventId }) {
                mapped.requiresPaymentAction = pastOccurrencesByTeam[workspaceID]?[index]
                    .requiresPaymentAction ?? false
                pastOccurrencesByTeam[workspaceID]?[index] = mapped
            }
        } catch {
            // Keep the last known event. A transient event refresh must not
            // hide the detail screen or discard the already loaded roster.
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
    }

    /// Who a request for the share reaches: accounts that still owe one here,
    /// their own or a guest's they brought, less the organizer who asks. The
    /// server sends by the same rule (`event_unpaid_payers`), so the number
    /// shown is the number of players who hear it.
    func unpaidPayers(for occurrence: FeedOccurrence) -> Set<UUID> {
        guard occurrence.price > 0 else { return [] }
        var payers = Set(
            roster(for: occurrence)
                .filter { $0.status == .awaitingPayment && !$0.isManual }
                .compactMap(\.paymentOwnerId)
        )
        if let currentUserID { payers.remove(currentUserID) }
        return payers
    }

    /// Whether anybody but me is seated here with an account behind him, which
    /// is what tells «everyone paid» from «nobody is on the list».
    func hasOtherPayers(for occurrence: FeedOccurrence) -> Bool {
        roster(for: occurrence).contains {
            guard $0.status != .waitlisted, !$0.isManual, let payer = $0.paymentOwnerId else { return false }
            return payer != currentUserID
        }
    }

    /// Why a request for the share has nobody to go to.
    private func nobodyOwes(for occurrence: FeedOccurrence) -> String {
        if occurrence.price <= 0 { return String(localized: "هذا الموعد مجاني، ما فيه قطة.") }
        return hasOtherPayers(for: occurrence)
            ? String(localized: "كل المسجلين دفعوا قطتهم.")
            : String(localized: "ما فيه لاعبين مسجلين لتذكيرهم.")
    }

    func paymentWasRequested(for occurrence: FeedOccurrence) -> Bool {
        let current = occurrencesByTeam.values
            .lazy
            .compactMap { $0.first(where: { $0.id == occurrence.id }) }
            .first
        return (current?.paymentReminderSentAt ?? occurrence.paymentReminderSentAt) != nil
    }

    /// Refreshes the organizer-only invitation responses for any event opened
    /// in detail, including events reached by a deep link outside Home's first
    /// six cards. Failures preserve the last known private response cache.
    func reloadMemberResponses(_ eventId: UUID) async {
        guard !isPreview, isCurrentTeamOwner, !isDebugMemberFixtureEvent(eventId) else { return }
        do {
            memberResponseRecordsByEvent[eventId] = try await EventService.shared
                .getEventMemberResponses(eventId: eventId)
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
    }

    private func applyParticipants(_ parts: [ParticipantRecord], to eventId: UUID) {
        rosterLoadFailedEventIDs.remove(eventId)
        rosterCache[eventId] = parts.map {
            FeedMember(id: $0.participantId,
                       name: $0.displayName ?? $0.guestName ?? "—",
                       // Waiting for a seat outranks anything about money:
                       // nobody on the queue owes for a seat they do not hold.
                       status: $0.isWaiting
                           ? .waitlisted
                           : ($0.isAwaitingPayment
                               ? .awaitingPayment
                               : ($0.isPending ? .paymentPending : .registered)),
                       userId: $0.userId,
                       addedBy: $0.addedBy,
                       isManual: $0.isManual,
                       joinedAt: $0.joinedAtDate,
                       // My own photo is already loaded with my profile, so my
                       // row shows it without waiting on the roster's copy.
                       avatarUrl: $0.avatarUrl
                           ?? ($0.userId == currentUserID ? avatarUrl : nil),
                       playerCardURL: $0.playerCardUrl,
                       // Same reasoning as the avatar: my own position is
                       // already loaded with my profile.
                       position: $0.playerPosition
                           ?? ($0.userId == currentUserID ? playerPosition : ""),
                       paymentReminderSentAt: $0.paymentReminderSentAtDate)
        }
        let mineSeated = parts.first {
            $0.userId == currentUserID && $0.guestName == nil && !$0.isWaiting
        }
        if let mine = mineSeated {
            myEventStatus[eventId] = mine.isAwaitingPayment
                ? .awaitingPayment
                : (mine.isPending ? .paymentPending : .registered)
        } else if parts.contains(where: { $0.userId == currentUserID && $0.isWaiting }) {
            myEventStatus[eventId] = .waitlisted
        } else {
            myEventStatus[eventId] = nil
        }
    }

    // MARK: Team selection / lifecycle
    func selectTeam(_ id: UUID) {
        guard id != selectedTeamID else { return }
        selectedTeamID = id
        onSelectWorkspace?(id)
        Task { await loadSelectedTeamData() }
    }

    /// Deletes (owner) or leaves (member) a workspace. Optimistically removes it
    /// locally; Home falls back to WelcomeView when none remain.
    func deleteTeam(_ id: UUID) {
        let isLocalDebugFixture = isDebugMemberFixtureTeam(id)
        let isOwner = ownerByTeam[id] == currentUserID
        removeTeamLocally(id)
        guard !isPreview, !isLocalDebugFixture else { return }
        Task {
            do {
                if isOwner { try await WorkspaceService.shared.deleteWorkspace(id: id) }
                else { try await WorkspaceService.shared.leaveWorkspace(id: id) }
            } catch { errorMessage = ServerErrorMessage.arabic(for: error) }
            // Re-sync from the server either way — confirms the delete, or
            // restores the row if the server refused it.
            await refresh()
        }
    }

    /// Keep the group visible until the server accepts the member's departure.
    func leaveTeam(_ id: UUID) async throws {
        guard !isOwner(ofTeamID: id) else {
            throw NSError(domain: "HomeStore.Leave", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "مشرف المجموعة لا يمكنه مغادرتها.")])
        }
        if !isPreview && !isDebugMemberFixtureTeam(id) {
            try await WorkspaceService.shared.leaveWorkspace(id: id)
        }
        removeTeamLocally(id)
    }

    private func removeTeamLocally(_ id: UUID) {
        let eventIDs = Set((occurrencesByTeam[id] ?? []).map(\.id)
            + (pastOccurrencesByTeam[id] ?? []).map(\.id))
        teams.removeAll { $0.id == id }
        occurrencesByTeam[id] = nil
        pastOccurrencesByTeam[id] = nil
        loadedPastTeamIDs.remove(id)
        pastBoundaryByTeam[id] = nil
        pastOffsetByTeam[id] = nil
        exhaustedPastTeamIDs.remove(id)
        plansByTeam[id] = nil
        membersByTeam[id] = nil
        joinPolicyByTeam[id] = nil
        joinRequestsByTeam[id] = nil
        pendingJoinCountByTeam[id] = nil
        #if DEBUG
        // A fixture group joined by its code can be left and joined again.
        HomeDebugMemberFixture.forgetJoinedGroup(id)
        #endif
        paymentMethodsByTeam[id] = nil
        eventRecordsByID = eventRecordsByID.filter { $0.value.workspaceId != id }
        ownerByTeam[id] = nil
        for eventID in eventIDs {
            rosterCache[eventID] = nil
            myEventStatus[eventID] = nil
            memberResponseByEvent[eventID] = nil
            memberResponseRecordsByEvent[eventID] = nil
        }
        if selectedTeamID == id, let next = teams.first?.id {
            selectedTeamID = next
            onSelectWorkspace?(next)
        } else if teams.isEmpty {
            onSelectWorkspace?(nil)
        }
    }

    /// Live invite-code preview for the join screen.
    func invitePreview(code: String) async -> WorkspaceInvitePreview? {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPreview, c.count >= 4 else { return nil }
        return try? await WorkspaceService.shared.getInvitePreview(code: c)
    }

    /// Uses an invite code. Nil on an invalid/unknown code. A group that asks
    /// for approval answers `.requested`: nothing was joined, so there is no
    /// group to load and Home stays where it is.
    @discardableResult
    func join(code rawCode: String) async -> JoinWorkspaceOutcome? {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !isPreview else { return nil }
        do {
            let outcome = try await WorkspaceService.shared.joinWorkspace(code: code)
            if case .joined(let wsId) = outcome {
                await showJoinedTeam(wsId)
            }
            return outcome
        } catch {
            return nil
        }
    }

    /// Creates the exercise from the wizard draft, then turns its plan into real
    /// dates. A failed date rolls the new exercise back, so the UI never reports
    /// one as ready without its dates and payment methods.
    @discardableResult
    /// Without a pick, this is the original flow: a new group and its events.
    /// With one, the event goes into an existing group when the picked people
    /// are exactly that group, and into a new group otherwise; either way the
    /// picked people are seated and told who added them.
    func createTeam(
        from draft: TeamDraft,
        pick: PlayerPick? = nil,
        sources: PickSources = .empty
    ) async throws -> CreateTeamOutcome {
        let name = draft.teamName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw NSError(
                domain: "HomeStore.CreateTeam",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "اكتب اسم التمرين أولًا.")]
            )
        }
        // A preview store has no backend behind it. Kept as its own guard so a
        // named exercise never reports the missing-name error instead.
        guard !isPreview else {
            throw NSError(
                domain: "HomeStore.CreateTeam",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "الإنشاء غير متاح في وضع المعاينة.")]
            )
        }
        #if DEBUG
        if CommunityScheduleFixture.isEnabled, let uid = currentUserID {
            for plan in draft.plans {
                if let message = plan.newSessionValidationError() {
                    throw NSError(domain: "HomeStore.Session", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: message])
                }
            }
            let team = FeedTeam(id: UUID(), name: name, symbol: draft.teamSymbol,
                                sport: Sport.named(draft.teamSymbol)?.key ?? "soccer",
                                color: draft.teamColor, avatarData: draft.avatarData,
                                memberCount: 1, inviteCode: "DEMO-LOCAL")
            debugLocalTeamIDs.insert(team.id)
            teams.append(team)
            ownerByTeam[team.id] = uid
            membersByTeam[team.id] = [FeedTeamMember(id: uid, displayName: profileName,
                                                    role: .admin, isPending: false)]
            occurrencesByTeam[team.id] = []
            for plan in draft.plans { _ = try addDebugSession(plan, teamID: team.id) }
            focusTeam(id: team.id)
            return .newTeam(team)
        }
        #endif
        let playerIds = pick.map { Array($0.selected) } ?? []

        if let pick, case .existing(let workspaceId) = pick.destination(ownedGroups: sources.groups) {
            do {
                try await createEvents(from: draft.plans, startDate: draft.startDate,
                                       in: workspaceId, playerIds: playerIds)
            } catch {
                errorMessage = ServerErrorMessage.arabic(for: error)
                throw error
            }
            selectedTeamID = workspaceId
            onSelectWorkspace?(workspaceId)
            await loadSelectedTeamData()
            return .existingTeam(workspaceId)
        }

        var createdWorkspace: WorkspaceRecord?
        do {
            let ws = try await WorkspaceService.shared.createWorkspace(
                name: name,
                sport: Sport.named(draft.teamSymbol)?.key ?? "soccer",
                color: draft.teamColor.rawValue
            )
            createdWorkspace = ws
            try await createEvents(from: draft.plans, startDate: draft.startDate,
                                   in: ws.id, playerIds: playerIds)

            let team = mapTeam(ws)
            teams.append(team)
            ownerByTeam[ws.id] = ws.ownerId
            membersByTeam[ws.id] = []
            selectedTeamID = ws.id
            onSelectWorkspace?(ws.id)
            await loadSelectedTeamData()      // pick up the events just created
            return .newTeam(team)
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
            if let workspace = createdWorkspace {
                try? await WorkspaceService.shared.deleteWorkspace(id: workspace.id)
                paymentMethodsByTeam[workspace.id] = nil
            }
            throw error
        }
    }

    /// Adds session(s) to the current workspace from one composed plan (same
    /// mapping as the wizard), then reloads the feed so they appear on Home.
    @discardableResult
    func addSession(_ plan: PlanDraft, in workspaceID: UUID? = nil) async throws -> FeedOccurrence? {
        let teamID = workspaceID ?? selectedTeamID
        guard isOwner(ofTeamID: teamID) else {
            throw NSError(domain: "HomeStore.Session", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "إنشاء المواعيد متاح للمشرف فقط.")])
        }
        if let message = plan.newSessionValidationError() {
            throw NSError(domain: "HomeStore.Session", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: message])
        }
        #if DEBUG
        if isDebugMemberFixtureTeam(teamID) {
            return try addDebugSession(plan, teamID: teamID)
        }
        #endif
        guard !isPreview else { return nil }
        do {
            let created = try await createEvents(from: [plan], startDate: Date(), in: teamID)
            await loadTeamData(teamID)
            return created.first.map(mapOccurrence)
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
            throw error
        }
    }

    /// Applies a composed plan back onto an existing event. The server performs
    /// the occurrence + optional series-template edit atomically and authorizes
    /// the current workspace owner, so the client can never leave half an edit.
    func updateSession(
        _ plan: PlanDraft,
        eventID: UUID,
        templateID: UUID? = nil,
        scope: EventEditScope = .occurrenceOnly
    ) async throws {
        guard !isPreview, !isDebugMemberFixtureEvent(eventID) else { return }
        let cal = Calendar(identifier: .gregorian)
        let start: Date
        if scope == .occurrenceOnly,
           templateID != nil,
           let originalStart = eventRecordsByID[eventID]?.startDate {
            // Editing one concrete occurrence changes its clock time without
            // re-selecting a different calendar occurrence of the weekday.
            start = combine(day: originalStart, time: plan.startTime, cal: cal)
        } else if plan.scheduleKind == .oneOff {
            start = combine(day: plan.oneOffDate, time: plan.startTime, cal: cal)
        } else if let weekday = plan.weekdays.sorted().first {
            let anchor = eventRecordsByID[eventID]
                .map { cal.startOfDay(for: $0.startDate) }
                ?? Date()
            start = nextWeekday(weekday, at: plan.startTime, onOrAfter: anchor, cal: cal)
        } else {
            start = combine(day: Date(), time: plan.startTime, cal: cal)
        }
        var end = combine(day: start, time: plan.endTime, cal: cal)
        if end <= start { end = cal.date(byAdding: .day, value: 1, to: end) ?? start.addingTimeInterval(5400) }
        do {
            let paymentMethodIds = try await persistPaymentMethods(for: plan, workspaceId: selectedTeamID)
            try await EventService.shared.updateEventWithScope(
                eventId: eventID,
                scope: scope.rpcValue,
                name: plan.name.trimmingCharacters(in: .whitespacesAndNewlines),
                location: plan.locationName,
                startDate: start,
                endDate: end,
                maxParticipants: plan.capacity,
                totalPrice: Int(plan.totalVenueCost.rounded()),
                latitude: plan.latitude,
                longitude: plan.longitude,
                paymentMethodIds: paymentMethodIds
            )
            // Its own RPC rather than another argument on update_event_with_scope:
            // switching back to a queue can seat people immediately, so the
            // server drains the waiting list in the same transaction.
            try await EventService.shared.setCapacityPolicy(
                eventId: eventID,
                policy: plan.capacityPolicy
            )
            if plan.mapsURLChanged {
                await saveMapLink(plan.mapsURL, eventID: eventID)
            }
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
            await loadSelectedTeamData()
            throw error
        }
        await loadSelectedTeamData()
    }

    /// Updates the exercise identity and the concrete event/template in one
    /// backend transaction, then replaces the local workspace snapshot before
    /// refreshing every event-derived surface for that exact team.
    func updateExerciseTemplate(
        plan: PlanDraft,
        symbol: String,
        teamID: UUID,
        eventID: UUID,
        templateID: UUID?
    ) async throws {
        guard !isPreview else { return }
        #if DEBUG
        // A fixture exercise has no rows to update, but it still has to answer
        // the edit — the whole point of the fixture is that a feature can be
        // tried without a backend. Returning early here meant saving changed
        // nothing at all: not the name, and not the sport, which is what picks
        // the photograph the card wears.
        if isDebugMemberFixtureEvent(eventID) {
            applyFixtureExerciseEdit(plan: plan, symbol: symbol, teamID: teamID, eventID: eventID)
            return
        }
        #endif

        let scope: EventEditScope = templateID == nil ? .occurrenceOnly : .seriesTemplate
        let cal = Calendar(identifier: .gregorian)
        let start: Date
        if scope == .occurrenceOnly,
           templateID != nil,
           let originalStart = eventRecordsByID[eventID]?.startDate {
            start = combine(day: originalStart, time: plan.startTime, cal: cal)
        } else if plan.scheduleKind == .oneOff {
            start = combine(day: plan.oneOffDate, time: plan.startTime, cal: cal)
        } else if let weekday = plan.weekdays.sorted().first {
            let anchor = eventRecordsByID[eventID]
                .map { cal.startOfDay(for: $0.startDate) }
                ?? Date()
            start = nextWeekday(weekday, at: plan.startTime, onOrAfter: anchor, cal: cal)
        } else {
            start = combine(day: Date(), time: plan.startTime, cal: cal)
        }

        var end = combine(day: start, time: plan.endTime, cal: cal)
        if end <= start {
            end = cal.date(byAdding: .hour, value: 1, to: start) ?? start
        }

        do {
            let paymentMethodSelection = try templateEditorPaymentSelection(
                for: plan,
                eventID: eventID
            )
            let result = try await EventService.shared.updateExerciseTemplate(
                workspaceId: teamID,
                eventId: eventID,
                scope: scope.rpcValue,
                workspaceName: plan.name,
                symbol: symbol,
                name: plan.name.trimmingCharacters(in: .whitespacesAndNewlines),
                location: plan.locationName,
                startDate: start,
                endDate: end,
                maxParticipants: plan.capacity,
                totalPrice: Int(plan.totalVenueCost.rounded()),
                latitude: plan.latitude,
                longitude: plan.longitude,
                paymentMethods: paymentMethodSelection.drafts,
                fallbackPaymentMethodIds: paymentMethodSelection.existingIDs
            )

            let priorMemberCount = teams.first(where: { $0.id == teamID })?.memberCount
            let updatedTeam = mapTeam(
                result.workspace,
                fallbackMemberCount: priorMemberCount
            )
            if let index = teams.firstIndex(where: { $0.id == teamID }) {
                teams[index] = updatedTeam
            } else {
                teams.append(updatedTeam)
            }
            ownerByTeam[teamID] = result.workspace.ownerId

            var cachedMethods = paymentMethodsByTeam[teamID] ?? []
            for method in result.paymentMethods {
                cachedMethods.removeAll { $0.id == method.id }
                cachedMethods.append(method)
            }
            paymentMethodsByTeam[teamID] = cachedMethods

            // Apply the authoritative rows before the best-effort refresh. A
            // transient read failure therefore cannot make a successful save
            // look reverted until the next app launch.
            eventRecordsByID[eventID] = result.event
            let occurrence = mapOccurrence(result.event)
            if let index = occurrencesByTeam[teamID]?.firstIndex(where: { $0.id == eventID }) {
                occurrencesByTeam[teamID]?[index] = occurrence
            } else {
                occurrencesByTeam[teamID, default: []].append(occurrence)
            }
            let refreshedPlan = synthesizePlan(from: result.event)
            if let index = plansByTeam[teamID]?.firstIndex(where: { $0.sourceEventID == eventID }) {
                plansByTeam[teamID]?[index] = refreshedPlan
            } else {
                plansByTeam[teamID, default: []].append(refreshedPlan)
            }
            if plan.mapsURLChanged {
                await saveMapLink(plan.mapsURL, eventID: eventID)
            }
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
            throw error
        }

        await loadTeamData(teamID)
    }

    /// Maps each wizard plan to real event(s). Backend recurrence is weekly-only,
    /// so a recurring plan with multiple weekdays becomes one weekly series per
    /// day; a one-off plan becomes a single non-recurring event.
    @discardableResult
    private func createEvents(
        from plans: [PlanDraft],
        startDate: Date,
        in workspaceId: UUID,
        playerIds: [UUID] = []
    ) async throws -> [EventRecord] {
        let cal = Calendar(identifier: .gregorian)
        let base = max(Date(), startDate)
        var createdEvents: [EventRecord] = []

        do {
            for plan in plans {
                let name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                if let message = plan.newSessionValidationError() {
                    throw NSError(domain: "HomeStore.Session", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: message])
                }
                let paymentMethodIds = try await persistPaymentMethods(for: plan, workspaceId: workspaceId)

                if plan.scheduleKind == .oneOff {
                    let start = combine(day: plan.oneOffDate, time: plan.startTime, cal: cal)
                    createdEvents.append(
                        try await createOneEvent(
                            plan,
                            name: name,
                            start: start,
                            recurrence: "none",
                            paymentMethodIds: paymentMethodIds,
                            in: workspaceId,
                            playerIds: playerIds,
                            cal: cal
                        )
                    )
                } else {
                    for weekday in plan.weekdays.sorted() {
                        let start = nextWeekday(weekday, at: plan.startTime, onOrAfter: base, cal: cal)
                        createdEvents.append(
                            try await createOneEvent(
                                plan,
                                name: name,
                                start: start,
                                recurrence: "weekly",
                                paymentMethodIds: paymentMethodIds,
                                in: workspaceId,
                                playerIds: playerIds,
                                cal: cal
                            )
                        )
                    }
                }
            }
        } catch {
            for event in createdEvents.reversed() {
                if let templateId = event.templateId {
                    try? await EventService.shared.endRecurrence(templateId: templateId)
                }
                try? await EventService.shared.deleteEvent(eventId: event.id)
            }
            throw error
        }
        return createdEvents
    }

    private func createOneEvent(
        _ plan: PlanDraft,
        name: String,
        start: Date,
        recurrence: String,
        paymentMethodIds: [UUID],
        in workspaceId: UUID,
        playerIds: [UUID] = [],
        cal: Calendar
    ) async throws -> EventRecord {
        var end = combine(day: start, time: plan.endTime, cal: cal)
        if end <= start { end = cal.date(byAdding: .hour, value: 1, to: start) ?? start }
        let event = try await EventService.shared.createEvent(
            workspaceId: workspaceId,
            name: name,
            location: plan.locationName,
            description: "",
            startDate: start,
            endDate: end,
            imageUrl: nil,
            maxParticipants: plan.capacity,
            totalPrice: Int(plan.totalVenueCost.rounded()),
            pricePerPerson: plan.pricePerPerson,
            latitude: plan.latitude,
            longitude: plan.longitude,
            recurrence: recurrence,
            paymentMethodIds: paymentMethodIds,
            capacityPolicy: plan.capacityPolicy,
            playerIds: playerIds
        )
        if !plan.mapsURL.isEmpty {
            await saveMapLink(plan.mapsURL, eventID: event.id)
        }
        return event
    }

    /// Saves every selected reusable destination and returns the immutable ids
    /// attached to this event. Provider uniqueness keeps the picker and server
    /// contract deterministic.
    private func persistPaymentMethods(for plan: PlanDraft, workspaceId: UUID) async throws -> [UUID] {
        let drafts = try validatedPaymentMethodDrafts(for: plan)
        guard !drafts.isEmpty else { return [] }

        var methods = paymentMethodsByTeam[workspaceId] ?? []
        var ids: [UUID] = []
        for draft in drafts {
            let record = try await ManualPaymentService.shared.upsertWorkspaceMethod(
                workspaceId: workspaceId,
                draft: draft
            )
            methods.removeAll { $0.id == record.id }
            methods.append(record)
            ids.append(record.id)
        }
        paymentMethodsByTeam[workspaceId] = methods
        return ids
    }

    /// The template editor sends destination drafts to the same RPC as the
    /// event/workspace update. If the owner's method catalog failed to load,
    /// retain the event's already-selected immutable IDs instead of clearing
    /// them or forcing a duplicate destination to be typed.
    private func templateEditorPaymentSelection(
        for plan: PlanDraft,
        eventID: UUID
    ) throws -> (drafts: [PaymentMethodDraft], existingIDs: [UUID]) {
        guard plan.totalVenueCost > 0 else { return ([], []) }
        if !plan.paymentMethods.isEmpty {
            return (try validatedPaymentMethodDrafts(for: plan), [])
        }

        let event = eventRecordsByID[eventID]
        let existingIDs = event?.paymentMethodIds.isEmpty == false
            ? event?.paymentMethodIds ?? []
            : event?.paymentMethodId.map { [$0] } ?? []
        guard !existingIDs.isEmpty else {
            throw invalidPaymentMethodSelectionError()
        }
        return ([], existingIDs)
    }

    private func validatedPaymentMethodDrafts(for plan: PlanDraft) throws -> [PaymentMethodDraft] {
        guard plan.totalVenueCost > 0 else { return [] }
        let drafts = plan.paymentMethods
        guard !drafts.isEmpty,
              drafts.allSatisfy(\.isValid),
              Set(drafts.map(\.provider)).count == drafts.count else {
            throw invalidPaymentMethodSelectionError()
        }
        return drafts
    }

    private func invalidPaymentMethodSelectionError() -> NSError {
        NSError(
            domain: "HomeStore.Payment",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: String(localized: "أضف وسيلة دفع صحيحة واحدة على الأقل قبل الحفظ.")]
        )
    }

    /// Next date matching `weekday` (1=Sun…7=Sat) at `time`, on or after `base`.
    private func nextWeekday(_ weekday: Int, at time: Date, onOrAfter base: Date, cal: Calendar) -> Date {
        let t = cal.dateComponents([.hour, .minute], from: time)
        var day = cal.startOfDay(for: base)
        for _ in 0..<8 {
            var comps = cal.dateComponents([.year, .month, .day], from: day)
            comps.hour = t.hour; comps.minute = t.minute
            if let candidate = cal.date(from: comps),
               cal.component(.weekday, from: candidate) == weekday, candidate >= base {
                return candidate
            }
            day = cal.date(byAdding: .day, value: 1, to: day) ?? day
        }
        return base
    }

    private func combine(day: Date, time: Date, cal: Calendar) -> Date {
        let d = cal.dateComponents([.year, .month, .day], from: day)
        let t = cal.dateComponents([.hour, .minute], from: time)
        var c = DateComponents()
        c.year = d.year; c.month = d.month; c.day = d.day; c.hour = t.hour; c.minute = t.minute
        return cal.date(from: c) ?? day
    }

    // MARK: Registration (event participation)

    /// Outcome of a registration attempt, for the register sheet to render.
    enum RegistrationOutcome {
        case success
        case failure(String)
        /// Every seat is taken, and this session keeps a queue. The caller
        /// offers to join it rather than reporting an error.
        case seatsFullOfferWaitlist
        /// Every seat is taken on a session that closes at capacity.
        case closedAtCapacity
        /// An ended workout in this group is still unpaid, so the server
        /// refused. The sheet offers to open it.
        case paymentOwed(eventId: UUID)
        /// A manually approved exercise: the organizer now has the request.
        case requested
    }

    /// Cancels only the visible occurrence. A recurring template remains live
    /// and can generate the following week's exercise as usual.
    func skip(
        _ occurrence: FeedOccurrence,
        reasonCode: String?,
        reasonText: String?
    ) async -> RegistrationOutcome {
        guard isCurrentTeamOwner else { return .failure(String(localized: "هذا الإجراء متاح لمشرف التمرين فقط.")) }
        if isPreview {
            updateOccurrence(occurrence.id) {
                $0.cancelledAt = .now
                $0.isCancelled = true
                $0.cancellationReasonCode = reasonCode
                $0.cancellationReasonText = reasonText
            }
            return .success
        }
        do {
            try await EventService.shared.cancelEventOccurrence(
                eventId: occurrence.id,
                reasonCode: reasonCode,
                reasonText: reasonText
            )
            await loadSelectedTeamData()
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Records an optional apology reason and frees any seat/payment request
    /// held by the current member in one server-side transaction.
    func decline(
        _ occurrence: FeedOccurrence,
        reasonCode: String?,
        reasonText: String?
    ) async -> RegistrationOutcome {
        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            #if DEBUG
            // Before the roster forgets what was given up: see HomeStore+PushPreview.swift.
            if !isPreview { previewWithdrawalPush(for: occurrence) }
            #endif
            removeMe(from: occurrence)
            memberResponseByEvent[occurrence.id] = .declined
            updateOccurrence(occurrence.id) { $0.memberResponse = .declined }
            return .success
        }
        do {
            try await EventService.shared.declineEvent(
                eventId: occurrence.id,
                reasonCode: reasonCode,
                reasonText: reasonText
            )
            memberResponseByEvent[occurrence.id] = .declined
            await loadSelectedTeamData()
            return .success
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(error.localizedDescription)
        }
    }

    func confirmPayment(for member: FeedMember, in occurrence: FeedOccurrence) async -> RegistrationOutcome {
        guard let creatorId = currentUserID,
              let joinerId = member.paymentOwnerId,
              isCurrentTeamOwner else {
            return .failure(String(localized: "لا يمكن تأكيد هذه الدفعة."))
        }
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            guard var rows = rosterCache[occurrence.id] else { return .success }
            for index in rows.indices where
                (rows[index].status == .paymentPending || rows[index].status == .awaitingPayment)
                    && rows[index].paymentOwnerId == joinerId {
                rows[index].status = .registered
            }
            rosterCache[occurrence.id] = rows
            return .success
        }
        #endif
        do {
            try await STCPayService.shared.confirmPayment(
                eventId: occurrence.id,
                joinerId: joinerId,
                creatorId: creatorId
            )
            await reloadRoster(occurrence.id)
            return .success
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(String(localized: "تعذر تأكيد الدفعة. حاول مرة أخرى."))
        }
    }

    func rejectPayment(for member: FeedMember, in occurrence: FeedOccurrence) async -> RegistrationOutcome {
        guard let creatorId = currentUserID,
              let joinerId = member.paymentOwnerId,
              isCurrentTeamOwner else {
            return .failure(String(localized: "لا يمكن إعادة فتح دفع هذه القطة."))
        }
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            guard var rows = rosterCache[occurrence.id] else { return .success }
            for index in rows.indices where
                rows[index].status == .paymentPending
                    && rows[index].paymentOwnerId == joinerId {
                rows[index].status = .awaitingPayment
            }
            rosterCache[occurrence.id] = rows
            return .success
        }
        #endif
        do {
            try await STCPayService.shared.resetPaymentDeclaration(
                eventId: occurrence.id,
                joinerId: joinerId,
                creatorId: creatorId
            )
            await reloadRoster(occurrence.id)
            return .success
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(String(localized: "تعذر إعادة فتح دفع القطة. حاول مرة أخرى."))
        }
    }

    /// Seats someone who does not use the app: the organizer types the name and
    /// the server creates a confirmed registration for them. On a paid exercise
    /// the money is settled with the organizer outside the app, so no payment
    /// request is raised.
    func addManualParticipant(named rawName: String, to occurrence: FeedOccurrence) async -> RegistrationOutcome {
        guard isCurrentTeamOwner else { return .failure(String(localized: "هذا الإجراء متاح لمشرف التمرين فقط.")) }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(String(localized: "اكتب اسم اللاعب أولًا.")) }

        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            appendManualParticipant(named: name, to: occurrence.id)
            return .success
        }

        do {
            let result = try await EventService.shared.addManualParticipant(
                eventId: occurrence.id,
                name: name
            )
            await reloadRoster(occurrence.id)
            switch result {
            case .added:
                return .success
            case .seatsFull:
                return .failure(String(localized: "اكتملت المقاعد لهذا الموعد."))
            case .duplicateName:
                return .failure(String(localized: "فيه لاعب مسجل بنفس الاسم. ميّزه باسم العائلة أو رقم."))
            case .registrationClosed:
                return .failure(String(localized: "التسجيل مقفل لهذا الموعد. افتحه من إعدادات الموعد ثم أضفه."))
            case .notPublished:
                return .failure(String(localized: "أرسل الموعد لأعضاء التمرين أولًا، بعدها تقدر تسجل لاعبين يدويًا."))
            case .cancelled:
                return .failure(String(localized: "هذا الموعد متخطى."))
            case .emptyName:
                return .failure(String(localized: "اكتب اسم اللاعب أولًا."))
            }
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(error.localizedDescription)
        }
    }

    /// Frees any seat on this exercise. Removing a member who paid for guests
    /// takes those seats too — the server owns that rule.
    func removeParticipant(_ member: FeedMember, from occurrence: FeedOccurrence) async -> RegistrationOutcome {
        guard isCurrentTeamOwner else {
            return .failure(String(localized: "هذا الإجراء متاح لمشرف التمرين فقط."))
        }

        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            rosterCache[occurrence.id]?.removeAll { $0.id == member.id }
            return .success
        }

        do {
            let result = try await EventService.shared.removeParticipant(participantId: member.id)
            await reloadRoster(occurrence.id)
            switch result {
            case .removed:
                return .success
            case .isCreator:
                return .failure(String(localized: "لا يمكن إزالة منظّم التمرين من قائمته."))
            case .notFound:
                return .success
            }
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(String(localized: "تعذر إزالة اللاعب. حاول مرة أخرى."))
        }
    }

    /// Result of nudging one player about their share. On success the caller
    /// gets the moment the button may be pressed again.
    enum PaymentReminderOutcome {
        case sent(nextAllowedAt: Date)
        case tooSoon(nextAllowedAt: Date)
        case failure(String)
    }

    /// Sends the player a push reminding them to pay. The hour-long cooldown is
    /// the server's, and the refreshed roster carries it back so the button
    /// stays disabled across reopenings of the sheet and across devices.
    func remindPayment(_ member: FeedMember, on occurrence: FeedOccurrence) async -> PaymentReminderOutcome {
        guard isCurrentTeamOwner else {
            return .failure(String(localized: "هذا الإجراء متاح لمشرف التمرين فقط."))
        }

        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            let nextAllowed = Date().addingTimeInterval(3600)
            updateRosterMember(member.id, on: occurrence.id) { $0.paymentReminderSentAt = Date() }
            return .sent(nextAllowedAt: nextAllowed)
        }

        do {
            let result = try await EventService.shared.remindParticipantPayment(
                eventId: occurrence.id,
                participantId: member.id
            )
            switch result {
            case .sent(let nextAllowedAt):
                updateRosterMember(member.id, on: occurrence.id) { $0.paymentReminderSentAt = Date() }
                return .sent(nextAllowedAt: nextAllowedAt)
            case .tooSoon(let nextAllowedAt):
                updateRosterMember(member.id, on: occurrence.id) {
                    $0.paymentReminderSentAt = nextAllowedAt.addingTimeInterval(-3600)
                }
                return .tooSoon(nextAllowedAt: nextAllowedAt)
            case .noAccount:
                return .failure(String(localized: "هذا اللاعب ما عنده حساب في التطبيق، فما يوصله تذكير."))
            case .isSelf:
                return .failure(String(localized: "هذا مقعدك أنت."))
            case .alreadyPaid:
                await reloadRoster(occurrence.id)
                return .failure(String(localized: "دفع قطته، ما يحتاج تذكير."))
            case .notFound:
                await reloadRoster(occurrence.id)
                return .failure(String(localized: "هذا اللاعب ما عاد مسجل في الموعد."))
            case .cancelled:
                return .failure(String(localized: "هذا الموعد متخطى."))
            }
        } catch {
            return .failure(String(localized: "تعذر إرسال التذكير. تحقق من اتصالك وحاول مرة أخرى."))
        }
    }

    /// Result of reminding the whole group, worded for a toast.
    enum MemberReminderOutcome {
        case sent(message: String)
        case failure(String)
    }

    /// One push to every member the reminder applies to. Recipients and the
    /// hour-long cooldown are the server's call.
    func remindMembers(
        _ kind: MemberReminderKind,
        on occurrence: FeedOccurrence
    ) async -> MemberReminderOutcome {
        guard isCurrentTeamOwner else {
            return .failure(String(localized: "هذا الإجراء متاح لمشرف التمرين فقط."))
        }

        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            guard kind == .payment else {
                return .sent(message: String(localized: "أُرسل التذكير إلى الأعضاء"))
            }
            let owing = unpaidPayers(for: occurrence).count
            guard owing > 0 else { return .failure(nobodyOwes(for: occurrence)) }
            updateOccurrence(occurrence.id) { $0.paymentReminderSentAt = .now }
            return .sent(message: String(localized: "أُرسل التذكير إلى \(owing.counted(.player))"))
        }

        do {
            let result = try await EventService.shared.remindEventMembers(
                eventId: occurrence.id,
                kind: kind
            )
            switch result {
            case .sent(let recipients, let nextAllowedAt):
                if kind == .payment {
                    updateOccurrence(occurrence.id) {
                        $0.paymentReminderSentAt = nextAllowedAt.addingTimeInterval(-3600)
                    }
                }
                return .sent(message: String(localized: "أُرسل التذكير إلى \(recipients.counted(.player))"))
            case .tooSoon(let nextAllowedAt):
                // Sent from another device: the page counts down from it too.
                if kind == .payment {
                    updateOccurrence(occurrence.id) {
                        $0.paymentReminderSentAt = nextAllowedAt.addingTimeInterval(-3600)
                    }
                }
                let minutes = max(Int(nextAllowedAt.timeIntervalSinceNow / 60), 1)
                return .failure(String(localized: "أرسلت تذكيرًا قبل قليل. تقدر ترسل غيره بعد \(minutes) دقيقة."))
            case .noRecipients:
                if kind == .register { return .failure(String(localized: "كل الأعضاء مسجلين في الموعد.")) }
                // Someone paid since the roster was read, or the sheet would
                // not have offered to ask him.
                await reloadRoster(occurrence.id)
                return .failure(nobodyOwes(for: occurrence))
            case .notPublished:
                return .failure(String(localized: "انشر الموعد أولًا، بعدها تقدر تذكّر الأعضاء."))
            case .cancelled:
                return .failure(String(localized: "هذا الموعد متخطى."))
            }
        } catch {
            return .failure(String(localized: "تعذر إرسال التذكير. تحقق من اتصالك وحاول مرة أخرى."))
        }
    }

    private func updateRosterMember(
        _ memberID: UUID,
        on eventID: UUID,
        _ change: (inout FeedMember) -> Void
    ) {
        guard var list = rosterCache[eventID],
              let index = list.firstIndex(where: { $0.id == memberID }) else { return }
        change(&list[index])
        rosterCache[eventID] = list
    }

    /// Removes someone from the current group. The list is updated first so the
    /// sheet it was invoked from closes onto a roster that already reflects it.
    ///
    /// - Parameter group: The group to remove him from; the selected one when
    ///   nil. The exercise details page names its own, which need not be the
    ///   one selected on Home.
    /// - Returns: Why it failed, or nil once he is out.
    @discardableResult
    func removeMember(_ userId: UUID, from group: UUID? = nil) async -> String? {
        let teamID = group ?? selectedTeamID
        let previous = membersByTeam[teamID] ?? []
        membersByTeam[teamID] = previous.filter { $0.id != userId }

        guard !isPreview, !isDebugMemberFixtureTeam(teamID) else { return nil }
        do {
            try await WorkspaceService.shared.removeMember(
                workspaceId: teamID,
                userId: userId
            )
            return nil
        } catch {
            membersByTeam[teamID] = previous
            let message = ServerErrorMessage.arabic(for: error)
            errorMessage = message
            return message
        }
    }

    // MARK: Player ratings

    /// True when this player can receive a rating from the current user:
    /// someone with an account who is not me. Reading one's own anonymous
    /// average is handled separately by `playerRating(for:)`.
    func canRate(_ member: FeedMember) -> Bool {
        guard let userId = member.userId else { return false }
        return userId != currentUserID
    }

    func playerRating(for member: FeedMember) async throws -> PlayerRatingSummary {
        guard let userId = member.userId else {
            throw NSError(
                domain: "HomeStore.Rating",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "هذا اللاعب بدون حساب.")]
            )
        }

        #if DEBUG
        if HomeDebugMemberFixture.isFixturePlayer(userId) {
            return debugRatingSummary(for: userId, position: member.position, sport: currentRatingSport)
        }
        #endif

        return try await RatingService.shared.getPlayerRating(
            workspaceId: selectedTeamID,
            userId: userId,
            sport: currentRatingSport
        )
    }

    /// My own rating, for my own card.
    ///
    /// `playerRating(for:)` takes a roster row, and I am not on my own roster
    /// when I am looking at my profile. This asks the same service for the same
    /// summary, addressed by account. Without a sport it is the selected
    /// group's.
    func myPlayerRating(in sport: RatingSport? = nil) async throws -> PlayerRatingSummary {
        let sport = sport ?? currentRatingSport
        guard let currentUserID else {
            throw NSError(
                domain: "HomeStore.Rating",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "لا يوجد حساب مسجّل.")]
            )
        }

        #if DEBUG
        if HomeDebugMemberFixture.isEnabled {
            return debugRatingSummary(for: currentUserID, position: position(in: sport) ?? "", sport: sport)
        }
        #endif

        guard let group = ratingGroupID(for: sport) else {
            // Nobody rates me in a sport none of my groups plays.
            return PlayerRatingSummary(position: position(in: sport) ?? "", hasRated: false, ratingsCount: 0,
                                       mine: nil, average: nil, averageOverall: nil, myOverall: nil)
        }
        return try await RatingService.shared.getPlayerRating(workspaceId: group, userId: currentUserID, sport: sport)
    }

    func submitPlayerRating(
        _ scores: PlayerRatingScores,
        for member: FeedMember
    ) async throws -> SubmitRatingResult {
        guard let userId = member.userId else { return .notAMember }

        #if DEBUG
        if HomeDebugMemberFixture.isFixturePlayer(userId) {
            let sport = currentRatingSport
            let before = debugRatingSummary(for: userId, position: member.position, sport: sport).averageOverall
            HomeDebugMemberFixture.submittedRatings[userId] = scores
            let after = debugRatingSummary(for: userId, position: member.position, sport: sport).averageOverall
            if let before, let after, before != after {
                debugRatingChanges[userId] = PlayerRatingChange(previousOverall: before,
                                                               currentOverall: after, changedAt: .now)
            }
            return .saved(debugRatingSummary(for: userId, position: member.position, sport: sport))
        }
        #endif

        return try await RatingService.shared.submitPlayerRating(
            workspaceId: selectedTeamID,
            userId: userId,
            scores: scores,
            sport: currentRatingSport
        )
    }

    #if DEBUG
    /// The fixture's rating backend: what I submitted, held in memory for the
    /// life of the session, blended with the seeded ratings so the average is
    /// a crowd's. Same shape and same arithmetic as the RPC, so the sheet
    /// cannot tell the two apart.
    private func debugRatingSummary(for playerID: UUID, position: String,
                                    sport: RatingSport = .football) -> PlayerRatingSummary {
        let resolved = PlayerPosition.resolved(from: position, in: sport)
        let seeded = HomeDebugMemberFixture.seededRatings(for: playerID, sport: sport)
        let mine = HomeDebugMemberFixture.submittedRatings[playerID]

        let all = seeded + (mine.map { [$0] } ?? [])
        guard !all.isEmpty else {
            return PlayerRatingSummary(
                position: position,
                hasRated: mine != nil,
                ratingsCount: 0,
                mine: mine,
                average: nil,
                averageOverall: nil,
                myOverall: mine?.overall(for: resolved),
            change: debugRatingChanges[playerID]
            )
        }

        // Man of the match rides on top of the crowd's numbers, as in the RPC.
        let bonus = sport == .football ? HomeDebugMemberFixture.matchAwardBonuses[playerID] ?? 0 : 0

        var averaged = PlayerRatingScores.neutral
        for attribute in sport.attributes {
            let total = all.reduce(0) { $0 + $1[attribute] }
            averaged[attribute] = MatchAwardBoost.boosted(roundedMean(total: total, count: all.count), by: bonus)
        }

        let overallTotal = all.reduce(0) { $0 + $1.overall(for: resolved) }
        let averageOverall = MatchAwardBoost.boosted(roundedMean(total: overallTotal, count: all.count), by: bonus)

        return PlayerRatingSummary(
            position: position,
            hasRated: mine != nil,
            ratingsCount: all.count,
            mine: mine,
            average: averaged,
            averageOverall: averageOverall,
            myOverall: mine?.overall(for: resolved),
            change: debugRatingChanges[playerID]
        )
    }

    /// PostgreSQL `round()` and the product rule both round a positive .5 up.
    /// Keeping the fixture in integer arithmetic makes it match the RPC exactly
    /// (Swift's default floating-point `.rounded()` is easy to change subtly).
    private func roundedMean(total: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((2 * total) + count) / (2 * count)
    }
    #endif

    func paymentDestination(for occurrence: FeedOccurrence) async throws -> PaymentDestination {
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            return HomeDebugMemberFixture.destination(for: occurrence)
        }
        #endif
        return try await ManualPaymentService.shared.getEventDestination(eventId: occurrence.id)
    }

    func guestPaymentDestination(for occurrence: FeedOccurrence) async throws -> PaymentDestination {
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            return HomeDebugMemberFixture.destination(for: occurrence)
        }
        #endif
        return try await ManualPaymentService.shared.getEventGuestDestination(eventId: occurrence.id)
    }

    /// Records the transfer after the player has reviewed the selected method.
    /// The resulting seats are payment-pending, not waitlisted.
    func submitRegistration(
        guests: [String],
        for occurrence: FeedOccurrence,
        expectedDestination: PaymentDestination
    ) async -> RegistrationOutcome {
        let cleanGuests = guests.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !isPreview else {
            let status: FeedRegStatus = occurrence.price > 0 ? .awaitingPayment : .registered
            appendMe(to: occurrence, as: status)
            appendGuests(cleanGuests, to: occurrence.id, as: status, capacity: occurrence.capacity)
            return .success
        }
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            guard expectedDestination.eventId == occurrence.id else {
                return .failure(String(localized: "بيانات الموعد غير متطابقة."))
            }
            let live = allOccurrences.first { $0.id == occurrence.id } ?? occurrence
            if !live.isRegistrationOpen() {
                return .failure(String(localized: "التسجيل في هذا الموعد لم يفتح بعد."))
            }
            if !cleanGuests.isEmpty, !live.registrationSettings.guestsAllowed {
                return .failure(String(localized: "تسجيل الضيوف موقف في هذا التمرين."))
            }
            if live.registrationSettings.approvalMode == .manual {
                if myRequestByEvent[occurrence.id] == .declined {
                    return .failure(String(localized: "لم يُقبل طلبك لهذا الموعد."))
                }
                myRequestByEvent[occurrence.id] = .pending
                memberResponseByEvent[occurrence.id] = nil
                updateOccurrence(occurrence.id) { $0.memberResponse = nil }
                previewRequestPush(for: occurrence)
                return .requested
            }
            // No payment method is chosen at registration any more: a paid
            // seat is simply taken and left owing until «دفع القطة».
            let localStatus: FeedRegStatus = occurrence.price > 0
                ? .awaitingPayment
                : .registered
            appendMe(to: occurrence, as: localStatus)
            // A full exercise seats nobody: the place is on the reserve list,
            // and the organizer hears of either. See HomeStore+PushPreview.swift.
            previewReservePush(for: occurrence)
            appendGuests(cleanGuests, to: occurrence.id, as: localStatus, capacity: occurrence.capacity)
            previewSeatPush(for: occurrence, guests: cleanGuests.count)
            memberResponseByEvent[occurrence.id] = nil
            updateOccurrence(occurrence.id) { $0.memberResponse = nil }
            return .success
        }
        #endif
        guard currentUserID != nil else { return .failure(String(localized: "يجب تسجيل الدخول أولاً.")) }
        do {
            // The seat first. Paying is its own act now, so no payment method
            // is chosen or snapshotted here.
            let status = try await EventService.shared.registerEventSeat(
                eventId: occurrence.id,
                guestNames: cleanGuests,
                expectedPricePerPerson: occurrence.price > 0 ? occurrence.price : nil
            )
            await reloadRoster(occurrence.id)
            switch status {
            case "submitted", "already_joined":
                memberResponseByEvent[occurrence.id] = nil
                updateOccurrence(occurrence.id) { $0.memberResponse = nil }
                return .success
            case "waitlisted":
                // The seat was gone, so the place is on the reserve list.
                memberResponseByEvent[occurrence.id] = nil
                updateOccurrence(occurrence.id) { $0.memberResponse = nil }
                return .success
            case "seats_full":
                // Full, but the organizer keeps a reserve list: the sheet asks
                // whether to take a place on it rather than reporting a dead end.
                return .seatsFullOfferWaitlist
            case "registration_closed_full":
                return .closedAtCapacity
            case "requested":
                myRequestByEvent[occurrence.id] = .pending
                memberResponseByEvent[occurrence.id] = nil
                updateOccurrence(occurrence.id) { $0.memberResponse = nil }
                return .requested
            case "request_declined":
                myRequestByEvent[occurrence.id] = .declined
                return .failure(String(localized: "لم يُقبل طلبك لهذا الموعد."))
            case "registration_not_open":
                await reloadOccurrence(occurrence.id)
                return .failure(String(localized: "التسجيل في هذا الموعد لم يفتح بعد."))
            case "guests_not_allowed":
                await reloadOccurrence(occurrence.id)
                return .failure(String(localized: "تسجيل الضيوف موقف في هذا التمرين."))
            case "registration_closed":
                return .failure(String(localized: "التسجيل مقفل لهذا الموعد."))
            case "not_published":
                return .failure(String(localized: "لم يُنشر هذا الموعد بعد."))
            case "cancelled":
                return .failure(String(localized: "هذا الموعد متخطى."))
            case "event_terms_changed":
                return .failure(String(localized: "غيّر المشرف مبلغ الموعد. أغلق النافذة وافتحها مجددًا لمراجعة المبلغ الجديد."))
            default:
                return .failure(String(localized: "تعذر إكمال التسجيل."))
            }
        } catch {
            await reloadRoster(occurrence.id)
            if let unpaid = PaymentOwed.unpaidEventID(in: error) {
                return .paymentOwed(eventId: unpaid)
            }
            return .failure(error.localizedDescription)
        }
    }

    /// «حوّلت المبلغ»: records that the player paid, for their own seat and any
    /// guest seats they still owe for. The organizer confirms it arrived.
    func declarePayment(
        for occurrence: FeedOccurrence,
        method: PaymentDestinationMethod
    ) async -> RegistrationOutcome {
        guard !isPreview else {
            setMyStatus(.paymentPending, on: occurrence)
            resolvePaymentAction(for: occurrence.id)
            #if DEBUG
            if let next = paymentArchiveDemoNext {
                occurrencesByTeam[selectedTeamID, default: []].append(next)
                paymentArchiveDemoNext = nil
            }
            #endif
            return .success
        }
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            setMyStatus(.paymentPending, on: occurrence)
            resolvePaymentAction(for: occurrence.id)
            return .success
        }
        #endif
        let workspaceID = teamID(for: occurrence)
        do {
            let status = try await EventService.shared.declareEventPayment(
                eventId: occurrence.id,
                paymentMethodId: method.paymentMethodId
            )
            await reloadRoster(occurrence.id)
            switch status {
            case "declared", "nothing_due", "free_event":
                // The transfer declaration is the member-facing completion
                // point. Move the old occurrence off the current shelf now,
                // while the success step is still covering Home, then fetch the
                // newly unlocked occurrence without delaying that success UI.
                resolvePaymentAction(for: occurrence.id)
                if let workspaceID {
                    Task { await loadTeamData(workspaceID) }
                }
                return .success
            case "payment_method_required", "event_terms_changed":
                return .failure(String(localized: "تغيّرت وسائل الدفع لهذا الموعد. أغلق النافذة وافتحها مجددًا."))
            default:
                return .failure(String(localized: "تعذر تسجيل التحويل."))
            }
        } catch {
            await reloadRoster(occurrence.id)
            return .failure(error.localizedDescription)
        }
    }

    /// A card payment was verified by the server. The seat is already
    /// confirmed in the database; this only brings the local roster and the
    /// shelf up to date, the same way a declared transfer does.
    func markCardPaid(for occurrence: FeedOccurrence) async {
        guard !isPreview else {
            setMyStatus(.registered, on: occurrence)
            resolvePaymentAction(for: occurrence.id)
            return
        }
        await reloadRoster(occurrence.id)
        resolvePaymentAction(for: occurrence.id)
        if let workspaceID = teamID(for: occurrence) {
            Task { await loadTeamData(workspaceID) }
        }
    }

    /// Removing a guest you added. The server frees the seat and, when the
    /// workout has not started and the seat was paid by card, returns that
    /// seat's share. The money is the server's business; this only refreshes
    /// what the roster shows.
    func removeMyGuest(
        _ member: FeedMember,
        from occurrence: FeedOccurrence
    ) async -> RegistrationOutcome {
        guard !isPreview else {
            rosterCache[occurrence.id]?.removeAll { $0.id == member.id }
            return .success
        }
        do {
            switch try await EventService.shared.removeMyGuest(participantId: member.id) {
            case .removed, .notFound:
                await reloadRoster(occurrence.id)
                if let workspaceID = teamID(for: occurrence) {
                    Task { await loadTeamData(workspaceID) }
                }
                return .success
            case .isCreator:
                return .failure(String(localized: "لا يمكن إزالة هذا المقعد."))
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Moves my own seat — and my unpaid guests' seats — to a new local state,
    /// for the paths that have no backend behind them.
    private func setMyStatus(_ status: FeedRegStatus, on occurrence: FeedOccurrence) {
        myEventStatus[occurrence.id] = status
        guard var roster = rosterCache[occurrence.id] else { return }
        for index in roster.indices where
            roster[index].paymentOwnerId == currentUserID
            && roster[index].status == .awaitingPayment {
            roster[index].status = status
        }
        rosterCache[occurrence.id] = roster
    }

    /// Clears the personal payment gate in both caches. History may already be
    /// loaded while the same row is also present in the live payment exception;
    /// updating only one copy would either leave it stuck on Home or keep it
    /// hidden from the archive until a manual refresh.
    private func resolvePaymentAction(for eventID: UUID) {
        for teamID in occurrencesByTeam.keys {
            guard let index = occurrencesByTeam[teamID]?.firstIndex(where: { $0.id == eventID }) else {
                continue
            }
            occurrencesByTeam[teamID]?[index].requiresPaymentAction = false
        }
        for teamID in pastOccurrencesByTeam.keys {
            guard let index = pastOccurrencesByTeam[teamID]?.firstIndex(where: { $0.id == eventID }) else {
                continue
            }
            pastOccurrencesByTeam[teamID]?[index].requiresPaymentAction = false
        }
    }

    /// Adds only new guest seats for a member who is already confirmed. This
    /// keeps their own registration untouched and charges only for the names
    /// entered in this follow-up request.
    func addGuests(
        _ guests: [String],
        to occurrence: FeedOccurrence,
        expectedDestination: PaymentDestination,
        withoutSelf: Bool = false
    ) async -> RegistrationOutcome {
        let cleanGuests = guests
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanGuests.isEmpty else {
            return .failure(String(localized: "أضف اسم لاعب واحد على الأقل."))
        }

        let localStatus: FeedRegStatus = occurrence.price > 0
            ? .awaitingPayment
            : .registered
        guard !isPreview else {
            appendGuests(cleanGuests, to: occurrence.id, as: localStatus, capacity: occurrence.capacity)
            return .success
        }
        #if DEBUG
        if isDebugMemberFixtureEvent(occurrence.id) {
            let live = allOccurrences.first { $0.id == occurrence.id } ?? occurrence
            if !live.registrationSettings.guestsAllowed {
                return .failure(String(localized: "تسجيل الضيوف موقف في هذا التمرين."))
            }
            if live.registrationSettings.approvalMode == .manual {
                return .failure(String(localized: "التسجيل في هذا التمرين بموافقة المشرف."))
            }
            if withoutSelf {
                guard myEventStatus[occurrence.id] == nil else {
                    return .failure(String(localized: "لديك تسجيل قائم في هذا الموعد."))
                }
            } else {
                guard myEventStatus[occurrence.id] == .registered
                        || myEventStatus[occurrence.id] == .awaitingPayment else {
                    return .failure(String(localized: "سجّل نفسك في الموعد أولًا."))
                }
            }
            guard expectedDestination.eventId == occurrence.id else {
                return .failure(String(localized: "بيانات الموعد غير متطابقة."))
            }
            appendGuests(cleanGuests, to: occurrence.id, as: localStatus, capacity: occurrence.capacity)
            return .success
        }
        #endif
        guard currentUserID != nil else { return .failure(String(localized: "يجب تسجيل الدخول أولاً.")) }

        do {
            let result = try await ManualPaymentService.shared.registerGuests(
                eventId: occurrence.id,
                guestNames: cleanGuests,
                expectedDestination: expectedDestination,
                withoutSelf: withoutSelf
            )
            await reloadRoster(occurrence.id)
            switch result {
            case .submitted:
                return .success
            case .seatsFull:
                return .failure(String(localized: "المقاعد المتبقية لا تكفي لكل الضيوف."))
            case .notRegistered:
                return .failure(String(localized: "لازم يكون تسجيلك مؤكد قبل إضافة ضيوف."))
            case .selfAlreadyRegistered:
                return .failure(String(localized: "أنت مسجل في الموعد. استخدم «سجّل معك أحد» لإضافة ضيوف."))
            case .selfRegistrationPending:
                return .failure(String(localized: "طلب تسجيلك ما زال بانتظار التأكيد. انتظر حسمه قبل تسجيل ضيف بدونك."))
            case .emptyGuests:
                return .failure(String(localized: "أضف اسم لاعب واحد على الأقل."))
            case .duplicateName:
                return .failure(String(localized: "أحد هذه الأسماء مسجل معك مسبقًا."))
            case .pendingGuestRequest:
                return .failure(String(localized: "عندك طلب ضيوف بانتظار تأكيد المشرف. انتظر تأكيده قبل إضافة طلب جديد."))
            case .creatorMissingPaymentMethod:
                return .failure(String(localized: "منظّم التمرين لم يضف وسيلة دفع لهذا الموعد بعد."))
            case .registrationClosed:
                return .failure(String(localized: "التسجيل مقفل لهذا الموعد."))
            case .eventTermsChanged:
                return .failure(String(localized: "غيّر المشرف مبلغ الموعد أو وسيلة الدفع. ارجع خطوة وراجع البيانات الجديدة."))
            case .notPublished:
                return .failure(String(localized: "لم يُنشر هذا الموعد بعد."))
            case .cancelled:
                return .failure(String(localized: "هذا الموعد متخطى."))
            }
        } catch {
            await reloadRoster(occurrence.id)
            if let unpaid = PaymentOwed.unpaidEventID(in: error) {
                return .paymentOwed(eventId: unpaid)
            }
            return .failure(error.localizedDescription)
        }
    }

    // MARK: Registration settings

    func registrationRequests(for occurrence: FeedOccurrence) -> [FeedRegistrationRequest] {
        requestsByEvent[occurrence.id] ?? []
    }

    /// Organizers get the pending requests; a member gets their own request,
    /// and only on an exercise that asks for approval or one they asked on.
    func reloadRegistrationRequests(_ eventId: UUID) async {
        guard !isPreview, !isDebugMemberFixtureEvent(eventId),
              let occurrence = allOccurrences.first(where: { $0.id == eventId }) else { return }
        do {
            if isOwner(of: occurrence) {
                requestsByEvent[eventId] = occurrence.registrationSettings.approvalMode == .manual
                    ? try await RegistrationSettingsService.shared.requests(eventID: eventId)
                    : []
            } else if occurrence.registrationSettings.approvalMode == .manual
                        || myRequestByEvent[eventId] != nil {
                myRequestByEvent[eventId] = try await RegistrationSettingsService.shared
                    .myRequest(eventID: eventId)
            }
        } catch {
            // Keep the last known requests; the roster above already loaded.
        }
    }

    /// Saves on this exercise, every later one of the same group, and the
    /// group's default. Returns the reason it failed, or nil.
    func updateRegistrationSettings(
        _ settings: RegistrationSettings,
        for occurrence: FeedOccurrence
    ) async -> String? {
        guard isOwner(of: occurrence) else { return String(localized: "هذا الإجراء للمشرف فقط.") }
        guard let teamID = teamID(for: occurrence) else { return ServerErrorMessage.general }
        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            applyRegistrationSettingsLocally(settings, teamID: teamID)
            return nil
        }
        do {
            let saved = try await RegistrationSettingsService.shared.update(
                eventID: occurrence.id,
                settings: settings
            )
            applyRegistrationSettingsLocally(settings, teamID: teamID, seatsRequests: false)
            updateOccurrence(occurrence.id) {
                $0.registrationOpensAt = saved.registrationOpensAt
                $0.registrationSettings = Self.registrationSettings(from: saved)
            }
            await reloadRoster(occurrence.id)
            return nil
        } catch {
            return ServerErrorMessage.arabic(for: error)
        }
    }

    func openRegistrationNow(for occurrence: FeedOccurrence) async -> String? {
        guard isOwner(of: occurrence) else { return String(localized: "هذا الإجراء للمشرف فقط.") }
        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            updateOccurrence(occurrence.id) { $0.registrationOpensAt = .now }
            return nil
        }
        do {
            let saved = try await RegistrationSettingsService.shared.openNow(eventID: occurrence.id)
            updateOccurrence(occurrence.id) {
                $0.registrationOpensAt = saved.registrationOpensAt ?? .now
            }
            return nil
        } catch {
            return ServerErrorMessage.arabic(for: error)
        }
    }

    /// Accepting seats the member and the guests they asked to bring.
    func respond(
        to request: FeedRegistrationRequest,
        accept: Bool,
        on occurrence: FeedOccurrence
    ) async -> String? {
        guard isOwner(of: occurrence) else { return String(localized: "هذا الإجراء للمشرف فقط.") }
        let seatsFull = String(localized: "المقاعد المتبقية لا تكفي لهذا الطلب.")
        if isPreview || isDebugMemberFixtureEvent(occurrence.id) {
            if accept, !seatRequestLocally(request, in: occurrence) { return seatsFull }
            requestsByEvent[occurrence.id]?.removeAll { $0.id == request.id }
            return nil
        }
        do {
            let result = try await RegistrationSettingsService.shared.respond(
                requestID: request.id,
                accept: accept
            )
            if result == .seatsFull { return seatsFull }
            requestsByEvent[occurrence.id]?.removeAll { $0.id == request.id }
            await reloadRoster(occurrence.id)
            return result == .cancelled ? String(localized: "هذا الموعد متخطى.") : nil
        } catch {
            return ServerErrorMessage.arabic(for: error)
        }
    }

    func withdrawRequest(from occurrence: FeedOccurrence) async -> String? {
        let previous = myRequestByEvent[occurrence.id]
        myRequestByEvent[occurrence.id] = nil
        guard !isPreview, !isDebugMemberFixtureEvent(occurrence.id) else { return nil }
        do {
            try await RegistrationSettingsService.shared.withdraw(eventID: occurrence.id)
            return nil
        } catch {
            myRequestByEvent[occurrence.id] = previous
            return ServerErrorMessage.arabic(for: error)
        }
    }

    /// Mirrors update_event_registration_settings for the paths with no
    /// server: every exercise of the group that has not finished takes the
    /// settings, and going back to automatic seats whoever was waiting.
    private func applyRegistrationSettingsLocally(
        _ settings: RegistrationSettings,
        teamID: UUID,
        seatsRequests: Bool = true
    ) {
        let now = Date.now
        guard let events = occurrencesByTeam[teamID] else { return }
        for event in events where !event.isPast(relativeTo: now) {
            updateOccurrence(event.id) {
                $0.registrationSettings = settings
                $0.registrationOpensAt = settings.opening?.opensAt(for: $0.startAt)
            }
            guard seatsRequests, settings.approvalMode == .auto,
                  let pending = requestsByEvent[event.id], !pending.isEmpty else { continue }
            // Member by member in no particular order, each before their guests.
            let byRequester = Dictionary(grouping: pending, by: \.requestedBy)
            for group in byRequester.values.shuffled() {
                for request in group.sorted(by: { !$0.isGuest && $1.isGuest }) {
                    _ = seatRequestLocally(request, in: event)
                }
            }
            requestsByEvent[event.id] = []
        }
    }

    @discardableResult
    private func seatRequestLocally(_ request: FeedRegistrationRequest, in occurrence: FeedOccurrence) -> Bool {
        var list = rosterCache[occurrence.id] ?? []
        let seated = list.filter { $0.status != .waitlisted }.count
        if occurrence.capacity > 0, seated + 1 > occurrence.capacity { return false }
        let status: FeedRegStatus = occurrence.price > 0 ? .awaitingPayment : .registered
        list.append(FeedMember(
            id: request.userId ?? request.id,
            name: request.name,
            status: status,
            userId: request.userId,
            addedBy: request.isGuest ? request.requestedBy : nil,
            joinedAt: .now,
            avatarUrl: request.avatarUrl,
            position: request.position
        ))
        rosterCache[occurrence.id] = list
        return true
    }

    /// Withdraw through the server operation that matches the current state,
    /// so pending payments, confirmed seats, and waitlist entries stay distinct.
    func withdraw(from occurrence: FeedOccurrence) {
        let status = myEventStatus[occurrence.id]
        removeMe(from: occurrence)
        guard !isPreview,
              !isDebugMemberFixtureEvent(occurrence.id),
              let uid = currentUserID else { return }
        Task {
            do {
                switch status {
                case .paymentPending:
                    _ = try await STCPayService.shared.cancelPending(eventId: occurrence.id, userId: uid)
                case .waitlisted:
                    try await STCPayService.shared.leaveWaitlist(eventId: occurrence.id, userId: uid)
                case .registered, .awaitingPayment:
                    try await EventService.shared.leaveEvent(eventId: occurrence.id)
                case nil:
                    break
                }
            } catch { errorMessage = ServerErrorMessage.arabic(for: error) }
            await reloadRoster(occurrence.id)
        }
    }

    private func appendMe(to occurrence: FeedOccurrence, as explicitStatus: FeedRegStatus? = nil) {
        guard myEventStatus[occurrence.id] == nil else { return }
        var list = rosterCache[occurrence.id] ?? []
        // Every seat that is not on the reserve list occupies capacity,
        // including one whose share is still owed. Counting only `.registered`
        // let an unpaid seat slip past the cap, and an explicit status used to
        // skip the check altogether — together they seated a nineteenth player
        // in eighteen places.
        let seated = list.filter { $0.status != .waitlisted }.count
        let isFull = occurrence.capacity > 0 && seated >= occurrence.capacity
        let status: FeedRegStatus = isFull ? .waitlisted : (explicitStatus ?? .registered)
        list.append(
            FeedMember(
                id: currentUserID ?? UUID(),
                name: profileName.isEmpty ? String(localized: "أنا") : profileName,
                status: status,
                userId: currentUserID
            )
        )
        rosterCache[occurrence.id] = list
        myEventStatus[occurrence.id] = status
    }

    private func appendGuests(
        _ names: [String],
        to eventId: UUID,
        as status: FeedRegStatus = .registered,
        capacity: Int = 0
    ) {
        guard !names.isEmpty else { return }
        var list = rosterCache[eventId] ?? []
        for name in names {
            // A guest takes a seat like anyone else, and joins the reserve
            // list once there is none left.
            let seated = list.filter { $0.status != .waitlisted }.count
            let isFull = capacity > 0 && seated >= capacity
            list.append(
                FeedMember(
                    id: UUID(),
                    name: name,
                    status: isFull ? .waitlisted : status,
                    addedBy: currentUserID
                )
            )
        }
        rosterCache[eventId] = list
    }

    /// Local-only echo of `add_manual_participant`, for previews and the debug
    /// member fixture, which never reach the backend.
    private func appendManualParticipant(named name: String, to eventId: UUID) {
        var list = rosterCache[eventId] ?? []
        list.append(
            FeedMember(
                id: UUID(),
                name: name,
                status: .registered,
                addedBy: currentUserID,
                isManual: true
            )
        )
        rosterCache[eventId] = list
    }

    private func removeMe(from occurrence: FeedOccurrence) {
        myEventStatus[occurrence.id] = nil
        if var list = rosterCache[occurrence.id] {
            let myDisplayName = profileName.isEmpty ? String(localized: "أنا") : profileName
            if let idx = list.firstIndex(where: {
                ($0.userId != nil && $0.userId == currentUserID) || $0.name == myDisplayName
            }) {
                list.remove(at: idx)
            }
            rosterCache[occurrence.id] = list
        }
    }


    #if DEBUG
    /// The same edit, applied to the copy the fixture holds in memory.
    private func applyFixtureExerciseEdit(
        plan: PlanDraft,
        symbol: String,
        teamID: UUID,
        eventID: UUID
    ) {
        let name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)

        if let index = teams.firstIndex(where: { $0.id == teamID }) {
            let team = teams[index]
            // `FeedTeam` is immutable in the fields that matter here, so the
            // group is rebuilt rather than edited.
            teams[index] = FeedTeam(
                id: team.id,
                name: name.isEmpty ? team.name : name,
                symbol: symbol,
                color: team.color,
                avatarData: team.avatarData,
                memberCount: team.memberCount,
                inviteCode: team.inviteCode,
                inviteURL: team.inviteURL
            )
        }

        let calendar = Calendar(identifier: .gregorian)
        updateOccurrence(eventID) { occurrence in
            let start = combine(day: occurrence.startAt, time: plan.startTime, cal: calendar)
            occurrence = FeedOccurrence(
                id: occurrence.id,
                title: name.isEmpty ? occurrence.title : name,
                startAt: start,
                endAt: combine(day: start, time: plan.endTime, cal: calendar),
                locationName: plan.locationName,
                capacity: plan.capacity,
                price: plan.totalVenueCost,
                isCancelled: occurrence.isCancelled,
                artIndex: occurrence.artIndex,
                latitude: plan.latitude,
                longitude: plan.longitude,
                isRecurring: occurrence.isRecurring,
                templateId: occurrence.templateId,
                paymentMethodIds: occurrence.paymentMethodIds,
                publishedAt: occurrence.publishedAt
            )
        }
    }
    #endif

    private func updateOccurrence(_ eventID: UUID, mutate: (inout FeedOccurrence) -> Void) {
        for teamID in occurrencesByTeam.keys {
            guard let index = occurrencesByTeam[teamID]?.firstIndex(where: { $0.id == eventID }) else { continue }
            mutate(&occurrencesByTeam[teamID]![index])
            break
        }
        // A finished session lives here, and one that has just finished lives
        // in both until the next load.
        for teamID in pastOccurrencesByTeam.keys {
            guard let index = pastOccurrencesByTeam[teamID]?.firstIndex(where: { $0.id == eventID }) else { continue }
            mutate(&pastOccurrencesByTeam[teamID]![index])
            break
        }
    }

    /// Builds the editor draft for the exact Home card the organizer selected.
    func editDraft(for occurrence: FeedOccurrence) -> PlanDraft? {
        guard let event = eventRecordsByID[occurrence.id] else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        var draft = PlanDraft()
        draft.name = event.name
        draft.weekdays = [calendar.component(.weekday, from: event.startDate)]
        draft.startTime = event.startDate
        draft.endTime = event.endDate
            ?? calendar.date(byAdding: .hour, value: 1, to: event.startDate)
            ?? event.startDate
        draft.locationName = event.location
        draft.mapsURL = mapLinksByEventID[occurrence.id] ?? ""
        draft.latitude = event.latitude ?? draft.latitude
        draft.longitude = event.longitude ?? draft.longitude
        draft.capacity = event.maxParticipants ?? draft.capacity
        draft.totalVenueCost = Double(event.totalPrice ?? 0)
        draft.scheduleKind = (event.isRecurring ?? false) ? .recurring : .oneOff
        draft.oneOffDate = event.startDate
        let methodIDs = event.paymentMethodIds.isEmpty
            ? event.paymentMethodId.map { [$0] } ?? []
            : event.paymentMethodIds
        draft.paymentMethods = methodIDs.compactMap { id in
            paymentMethodsByTeam[event.workspaceId ?? selectedTeamID]?.first { $0.id == id }
        }.map(PaymentMethodDraft.init(record:))
        return draft
    }

    /// The venue link the organizer pasted for this workout, or nil. Asked of
    /// the server once per event; a failed read is not cached, so the next
    /// tap tries again.
    @discardableResult
    func loadMapLink(for eventID: UUID) async -> String? {
        if let cached = mapLinksByEventID[eventID] { return cached.isEmpty ? nil : cached }
        // A fixture exercise is on no server, so there is no link to ask for.
        guard !isPreview, !isDebugMemberFixtureEvent(eventID) else { return nil }
        do {
            let link = try await EventService.shared.eventMapLink(eventId: eventID)
            mapLinksByEventID[eventID] = link ?? ""
            return link
        } catch {
            return nil
        }
    }

    /// Keeps the link the organizer pasted. Best effort: the workout itself is
    /// already saved, and directions still work from the pin without it.
    private func saveMapLink(_ url: String, eventID: UUID) async {
        do {
            try await EventService.shared.setEventMapLink(eventId: eventID, url: url)
            // Other occurrences of the series share the link; drop them all.
            mapLinksByEventID = [eventID: url]
        } catch {
            errorMessage = ServerErrorMessage.arabic(for: error)
        }
    }

    /// Resolves a notification deep link into the live Home occurrence,
    /// switching workspaces first when the invitation belongs elsewhere.
    func occurrenceForDeepLink(eventID: UUID) async throws -> FeedOccurrence? {
        if let cached = occurrences.first(where: { $0.id == eventID }) { return cached }
        #if DEBUG
        // Any fixture group, not only the member one: a push preview can point
        // at an exercise in a group the tester runs, and looking that up on
        // the server would fail for an id no server has.
        if isDebugMemberFixtureEvent(eventID),
           let fixtureHome = occurrencesByTeam.first(where: { entry in
               isDebugMemberFixtureTeam(entry.key) && entry.value.contains { $0.id == eventID }
           }),
           let fixtureOccurrence = fixtureHome.value.first(where: { $0.id == eventID }) {
            selectedTeamID = fixtureHome.key
            onSelectWorkspace?(fixtureHome.key)
            return fixtureOccurrence
        }
        #endif
        guard !isPreview else { return nil }

        let event = try await EventService.shared.getEventById(eventID)
        guard let workspaceID = event.workspaceId else { return nil }

        // Revalidate membership so a newly joined workspace can be selected,
        // while a public event link never borrows the role of another group.
        let workspaceRecords = try await WorkspaceService.shared.getMyWorkspaces()
        guard workspaceRecords.contains(where: { $0.id == workspaceID }) else {
            return nil
        }
        let priorCounts = Dictionary(
            uniqueKeysWithValues: teams.map { ($0.id, $0.memberCount) }
        )
        teams = workspaceRecords.map { mapTeam($0, fallbackMemberCount: priorCounts[$0.id]) }
        ownerByTeam = Dictionary(uniqueKeysWithValues: workspaceRecords.map { ($0.id, $0.ownerId) })
        applyJoinState(from: workspaceRecords)
        selectedTeamID = workspaceID
        onSelectWorkspace?(workspaceID)

        await loadSelectedTeamData()
        eventRecordsByID[event.id] = event

        // Upcoming events resolve from the refreshed feed. A cancelled or just
        // ended occurrence can fall outside that query but still has a valid
        // notification destination, so map the resolved record directly.
        return occurrences.first(where: { $0.id == eventID }) ?? mapOccurrence(event)
    }

    // MARK: Profile
    /// What the profile sheet did to the photo. An optional `Data` could only
    /// say "here is a new one" or "nothing to report", and clearing the photo is
    /// neither — spelling the three cases out keeps "no new photo" from being
    /// mistaken for "remove the one on file".
    enum AvatarEdit {
        case unchanged
        case replaced(Data)
        /// The picture my card was made from.
        case card(Data)
        /// `cardToo` when that leaves out the one my card offers as well.
        case removed(cardToo: Bool)
    }

    /// Optimistically applies the profile edit, then persists name / position /
    /// avatar. STC Pay number is edited elsewhere.
    func saveProfile(name: String, avatar: AvatarEdit, playerPosition: String) {
        profileName = name
        self.playerPosition = playerPosition
        switch avatar {
        case .unchanged: break
        case .replaced(let data): (avatarData, wearsCardPhoto) = (data, false)
        case .card(let data): (avatarData, wearsCardPhoto) = (data, true)
        case .removed: (avatarData, avatarUrl, wearsCardPhoto) = (nil, nil, false)
        }
        guard !isPreview else { return }
        if let currentUserID {
            switch avatar {
            case .card: rememberTurnedDown(false, user: currentUserID)
            case .removed(cardToo: true): rememberTurnedDown(true, user: currentUserID)
            default: break
            }
        }
        #if DEBUG
        if currentUserID == HomeDebugMemberFixture.memberFallbackID {
            HomeDebugMemberFixture.keptPhoto = wearsCardPhoto ? nil : avatarData
            if case .removed(cardToo: false) = avatar { Task { await fillEmptyPhoto() } }
            return
        }
        #endif
        writeProfile { [self] in
            // Nil leaves the picture on file alone: this phone may not know of
            // one he has put up from another.
            var newUrl: String?
            var removes = false
            switch avatar {
            case .unchanged:
                break
            case .replaced(let data):
                if let uid = currentUserID,
                   let uploaded = await AuthService.shared.uploadAvatar(userId: uid, imageData: data) {
                    newUrl = uploaded
                    // Unless he has changed it again since.
                    if avatarData == data { avatarUrl = uploaded }
                }
            case .card(let data):
                await AuthService.shared.setTurnedDownCardPhoto(false)
                if let uid = currentUserID,
                   let uploaded = await AuthService.shared.uploadAvatar(userId: uid, imageData: data, fromCard: true) {
                    newUrl = uploaded
                    if avatarData == data { avatarUrl = uploaded }
                }
            case .removed(let cardToo):
                // Before the row: a profile with no picture and no word of
                // this is one the card fills.
                if cardToo { await AuthService.shared.setTurnedDownCardPhoto(true) }
                removes = true
            }
            try? await AuthService.shared.updateProfile(name: name, position: playerPosition, avatarUrl: newUrl,
                                                        removesAvatar: removes)
            // The row is what every roster reads, so it goes first: if the file
            // outlives this call nobody can reach it, whereas a file deleted
            // ahead of a failed update would leave rosters on a dead URL.
            if case .removed = avatar, let uid = currentUserID {
                await AuthService.shared.deleteAvatar(userId: uid)
            }
            if case .removed(cardToo: false) = avatar { Task { await fillEmptyPhoto() } }
        }
    }

    // MARK: Mappers
    private func mapTeam(
        _ ws: WorkspaceRecord,
        fallbackMemberCount: Int? = nil
    ) -> FeedTeam {
        FeedTeam(id: ws.id, name: ws.name, symbol: ws.symbol ?? "figure.soccer",
                 sport: ws.sport ?? Sport.named(ws.symbol ?? "")?.key ?? "soccer",
                 color: TeamColor(rawValue: ws.color ?? "") ?? TeamColor.allCases[0],
                 avatarData: nil,
                 memberCount: ws.memberCount ?? fallbackMemberCount ?? 0,
                 inviteCode: ws.inviteCode ?? "",
                 inviteURL: ws.inviteURL)
    }

    private func mapMember(_ m: WorkspaceMemberRecord) -> FeedTeamMember {
        FeedTeamMember(id: m.userId, displayName: m.displayName ?? String(localized: "عضو"),
                       role: m.isOwner ? .admin : .member, isPending: false,
                       avatarUrl: m.avatarUrl, position: m.position ?? "", playerCardURL: m.playerCardUrl)
    }

    /// A member as the player sheet takes him, opened from a group's list
    /// rather than from a session's roster.
    func player(for member: FeedTeamMember) -> FeedMember {
        FeedMember(
            id: member.id,
            name: member.displayName,
            status: .registered,
            userId: member.id,
            avatarUrl: member.avatarUrl,
            // A server from before the member list carried cards leaves this
            // empty; a session he registered for may still have brought it.
            playerCardURL: member.playerCardURL
                ?? rosterCache.values.lazy.joined().first { $0.userId == member.id && $0.playerCardURL != nil }?
                    .playerCardURL,
            position: member.position
        )
    }

    private func mapOccurrence(_ ev: EventRecord) -> FeedOccurrence {
        let methodIDs = ev.paymentMethodIds.isEmpty
            ? ev.paymentMethodId.map { [$0] } ?? []
            : ev.paymentMethodIds
        return FeedOccurrence(id: ev.id, title: ev.name, startAt: ev.startDate,
                              endAt: ev.endDate,
                              locationName: ev.location, capacity: ev.maxParticipants ?? 0,
                              price: ev.pricePerPerson ?? Double(ev.totalPrice ?? 0),
                              isCancelled: ev.cancelledAt != nil, artIndex: Self.stableIndex(ev.id),
                              latitude: ev.latitude, longitude: ev.longitude,
                              isRecurring: ev.isRecurring ?? false, templateId: ev.templateId,
                              paymentMethodIds: methodIDs,
                              publishedAt: ev.publishedAt,
                              cancelledAt: ev.cancelledAt,
                              cancellationReasonCode: ev.cancellationReasonCode,
                              cancellationReasonText: ev.cancellationReasonText,
                              paymentReminderSentAt: ev.paymentReminderSentAt,
                              memberResponse: ev.myResponseStatus.flatMap(FeedMemberResponse.init(rawValue:)),
                              requiresPaymentAction: ev.requiresPaymentAction,
                              capacityPolicy: ev.capacityPolicy ?? .waitlist,
                              registrationLocked: ev.registrationLocked ?? false,
                              registrationOpensAt: ev.registrationOpensAt,
                              registrationSettings: Self.registrationSettings(from: ev))
    }

    static func registrationSettings(from ev: EventRecord) -> RegistrationSettings {
        let opening: RegistrationOpeningRule? = if let days = ev.registrationOpenDaysBefore,
                                                   let minute = ev.registrationOpenMinute {
            RegistrationOpeningRule(daysBefore: days, minuteOfDay: minute)
        } else {
            nil
        }
        return RegistrationSettings(
            opening: opening,
            approvalMode: ev.approvalMode ?? .auto,
            guestsAllowed: ev.guestsAllowed ?? true
        )
    }

    /// Gap: there is no per-workspace template list, so the team-detail "session"
    /// card is synthesized from the earliest upcoming event.
    private func synthesizePlan(from ev: EventRecord) -> FeedPlan {
        let cal = Calendar(identifier: .gregorian)
        let weekday = cal.component(.weekday, from: ev.startDate)
        let end = ev.endDate ?? cal.date(byAdding: .hour, value: 2, to: ev.startDate) ?? ev.startDate
        let methodIDs = ev.paymentMethodIds.isEmpty
            ? ev.paymentMethodId.map { [$0] } ?? []
            : ev.paymentMethodIds
        let storedMethods = methodIDs.compactMap { methodID in
            paymentMethodsByTeam[ev.workspaceId ?? selectedTeamID]?.first { $0.id == methodID }
        }
        return FeedPlan(id: ev.templateId ?? ev.id, name: ev.name, weekdays: [weekday],
                        startTime: ev.startDate, endTime: end, startDate: ev.startDate, endDate: nil,
                        price: ev.pricePerPerson ?? Double(ev.totalPrice ?? 0),
                        totalVenueCost: Double(ev.totalPrice ?? 0), currency: String(localized: "ر.س"),
                        capacity: ev.maxParticipants ?? 0,
                        capacityPolicy: ev.capacityPolicy ?? .waitlist,
                        latitude: ev.latitude ?? 24.7136, longitude: ev.longitude ?? 46.6753,
                        locationName: ev.location, locationAddress: "",
                        sourceEventID: ev.id,
                        sourceTemplateID: (ev.isRecurring ?? false) ? ev.templateId : nil,
                        paymentMethods: storedMethods.map(PaymentMethodDraft.init(record:)))
    }

    static func stableIndex(_ id: UUID) -> Int {
        let sum = id.uuidString.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return sum % 3
    }

    // MARK: Preview seed (no network) — used by #Previews and HomeStore.preview
    private func seedPreview() {
        profileName = "نايف"
        playerPosition = "وسط"
        currentUserID = UUID()
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        func at(_ days: Int, _ hour: Int) -> Date {
            let base = cal.date(byAdding: .day, value: days, to: now) ?? now
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: base) ?? base
        }

        let teamA = FeedTeam(id: UUID(), name: "رفاق الملعب", symbol: "figure.run", avatarData: nil, memberCount: 12, inviteCode: "MLB-4827")
        let teamB = FeedTeam(id: UUID(), name: "نادي الفجر", symbol: "figure.cooldown", avatarData: nil, memberCount: 8, inviteCode: "FJR-1193")
        teams = [teamA, teamB]
        selectedTeamID = teamA.id
        ownerByTeam[teamA.id] = currentUserID
        ownerByTeam[teamB.id] = currentUserID

        let a1 = FeedOccurrence(id: UUID(), title: "كورة الثلاثاء", startAt: at(2, 20),
                                locationName: "ملعب النخيل", capacity: 14, price: 25, isCancelled: false, artIndex: 0)
        let a2 = FeedOccurrence(id: UUID(), title: "تمرين الجري", startAt: at(4, 6),
                                locationName: "كورنيش الرياض", capacity: 20, price: 0, isCancelled: false, artIndex: 1)
        let b1 = FeedOccurrence(id: UUID(), title: "تمرين الصباح", startAt: at(1, 7),
                                locationName: "منتزه السلام", capacity: 16, price: 0, isCancelled: false, artIndex: 1)
        occurrencesByTeam = [teamA.id: [a1, a2], teamB.id: [b1]]

        let pool = ["سلطان", "عبدالله", "فهد", "تركي", "ماجد", "خالد", "نواف"]
        rosterCache = [
            a1.id: pool.prefix(9).map { FeedMember(id: UUID(), name: $0, status: .registered) },
            a2.id: pool.map { FeedMember(id: UUID(), name: $0, status: .registered) },
            b1.id: pool.prefix(5).map { FeedMember(id: UUID(), name: $0, status: .registered) },
        ]

        plansByTeam = [
            teamA.id: [FeedPlan(id: UUID(), name: "تمرين الأسبوع", weekdays: [3, 6],
                                startTime: at(0, 20), endTime: at(0, 22),
                                startDate: at(-30, 20), endDate: nil,
                                price: 25, totalVenueCost: 350, currency: String(localized: "ر.س"), capacity: 14, capacityPolicy: .waitlist,
                                latitude: 24.7743, longitude: 46.7386,
                                locationName: "ملعب النخيل", locationAddress: "حي النخيل، الرياض")],
            teamB.id: [],
        ]
        membersByTeam = [
            teamA.id: [FeedTeamMember(id: UUID(), displayName: "نايف", role: .admin, isPending: false)]
                + pool.prefix(6).map { FeedTeamMember(id: UUID(), displayName: $0, role: .member, isPending: false) },
            teamB.id: [FeedTeamMember(id: UUID(), displayName: "نايف", role: .admin, isPending: false)],
        ]
    }
}
