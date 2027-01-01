import SwiftUI
import Combine

/// Event detail page — the designer's OccurrenceDetailView (member view) bound
/// to HomeStore, including the manual-payment registration and review flow.
struct EventDetailView: View {
    @Bindable var feed: HomeStore
    /// Keep the navigation payload only as a recovery snapshot. Editing the
    /// exercise template replaces the event and workspace values in HomeStore
    /// while this full-screen detail remains presented, so rendering this copy
    /// directly would leave the old title, terms and sport photograph onscreen
    /// until the person closed and reopened the page.
    private let initialOccurrence: FeedOccurrence
    private let initialArtName: String
    var onOverduePaymentCompleted: ((FeedOccurrence) -> Void)? = nil
    var schedulePresentation: EventSchedulePresentation? = nil
    @State private var completedOverduePayment = false
    var initiallyShowsRegistration = false
    #if DEBUG
    /// Opens the post-registration guest flow for deterministic simulator QA.
    var initiallyShowsGuestRegistration = false
    /// Opens the guest-without-self flow for deterministic simulator QA.
    var initiallyShowsGuestOnlyRegistration = false
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var showWithdrawConfirm = false
    @State private var showRegisterFlow = false
    @State private var showRegistrationSettingsOnboarding = false
    /// Adding a companion asks a single question, so it gets the one-field
    /// sheet, paid or free. A paid guest's share is settled later with the
    /// member's own from «دفع القطة».
    @State private var showCompanionSheet = false
    @State private var showPaymentReview = false
    @State private var showCardSheet = false
    /// Between the pay tap and the server's answer about what is owed.
    @State private var isLoadingQuote = false
    /// Apple Pay said yes and the server is deciding. Held until the roster has
    /// reloaded, so the spinner hands straight over to the paid badge instead of
    /// flashing the old pay button in between.
    @State private var isConfirmingPayment = false
    @State private var paymentActionInFlight: UUID?
    @State private var memberAwaitingRejection: FeedMember?
    @State private var actionErrorMessage: String?
    @State private var handledInitialRegistration = false
    @State private var showManualAdd = false
    @State private var scheduleClock = Date.now
    @State private var showMemberReminder = false
    @State private var showPaymentRequest = false
    @State private var reminderToast: String?
    @State private var memberAwaitingRemoval: FeedMember?
    @State private var memberInDetails: FeedMember?
    @State private var removalInFlight: UUID?
    @State private var showDeclinedResponses = false
    @State private var showExerciseSettings = false
    @State private var isOpeningRegistration = false
    @State private var requestInFlight: UUID?
    @State private var withdrawingRequest = false
    /// The man of the match of a finished session.
    @State private var award: MatchAwardEntry
    /// Captures the group behind this occurrence while its translucent details
    /// page is open. The optional itself drives the horizontal transition.
    @State private var exerciseDetailsTeamID: UUID?
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The page's safe area, measured outside the full-bleed canvas.
    @State private var pageSafeArea = EdgeInsets()
    /// The saved split, held here so the section under the progress bar
    /// redraws the moment the lineup page closes.
    @State private var lineupPlan: LineupPlan?
    /// A stable copy keeps the card that launched the transition available
    /// until it has flown home, even if the editor replaces or deletes the
    /// saved plan while the detail page is still presented.
    @State private var lineupTransitionTeams: LineupTeams?
    /// The card the lineup page grows out of. A card stays in this view tree so
    /// it can travel to the top of the detail page as one continuous surface,
    /// like Wallet, instead of zooming an entire cover from the card's frame.
    @Namespace private var lineupZoom
    /// Only the empty-state entry still needs a cover: it opens the editor and
    /// has no team card to carry into a read-only detail page.
    @State private var lineupCoverPresentation: LineupZoomSource?
    /// The selected team is overlaid in this same hierarchy for the Wallet
    /// transition. Details arrive on a second beat, after the card has lifted.
    @State private var lineupCardPresentation: LineupSide?
    @State private var lineupCardExpanded = false
    @State private var lineupBackdropVisible = false
    @State private var lineupDetailsVisible = false
    @State private var lineupCardSettled = false
    @State private var lineupCardIsClosing = false
    @State private var lineupTransitionTask: Task<Void, Never>?
    /// Set when a lineup is saved and this person has not said what they think
    /// of the feature yet. The question waits for the lineup page to close —
    /// a sheet raised while a cover is dismissing has nothing to sit on.
    /// Live top edge of the content panel, in scroll-viewport coordinates. The blurred
    /// artwork is revealed from here down, so the frost follows the panel
    /// through every scroll and every added row.
    @State private var frostPosition = EventDetailFrostPosition()
    @State private var detailScrollPosition = ScrollPosition(edge: .top)
    @State private var scheduleScrollSession = ScheduleScrollSession()

    #if DEBUG
    init(
        feed: HomeStore,
        occurrence: FeedOccurrence,
        artName: String = "ExerciseArt1",
        onOverduePaymentCompleted: ((FeedOccurrence) -> Void)? = nil,
        initiallyShowsRegistration: Bool = false,
        schedulePresentation: EventSchedulePresentation? = nil,
        initiallyShowsGuestRegistration: Bool = false,
        initiallyShowsGuestOnlyRegistration: Bool = false
    ) {
        self.feed = feed
        self.initialOccurrence = occurrence
        self.initialArtName = artName
        _award = State(initialValue: MatchAwardEntry(eventID: occurrence.id))
        self.onOverduePaymentCompleted = onOverduePaymentCompleted
        self.initiallyShowsRegistration = initiallyShowsRegistration
        self.schedulePresentation = schedulePresentation
        self.initiallyShowsGuestRegistration = initiallyShowsGuestRegistration
        self.initiallyShowsGuestOnlyRegistration = initiallyShowsGuestOnlyRegistration
    }
    #else
    init(
        feed: HomeStore,
        occurrence: FeedOccurrence,
        artName: String = "ExerciseArt1",
        onOverduePaymentCompleted: ((FeedOccurrence) -> Void)? = nil,
        initiallyShowsRegistration: Bool = false,
        schedulePresentation: EventSchedulePresentation? = nil
    ) {
        self.feed = feed
        self.initialOccurrence = occurrence
        self.initialArtName = artName
        _award = State(initialValue: MatchAwardEntry(eventID: occurrence.id))
        self.onOverduePaymentCompleted = onOverduePaymentCompleted
        self.initiallyShowsRegistration = initiallyShowsRegistration
        self.schedulePresentation = schedulePresentation
    }
    #endif

    /// The event id is stable across template edits. Prefer the refreshed store
    /// value and fall back to the navigation snapshot only while a reload is in
    /// flight or after the event leaves the active caches.
    private var occurrence: FeedOccurrence {
        feed.allOccurrences.first { $0.id == initialOccurrence.id }
            ?? initialOccurrence
    }

    /// Sport artwork belongs to the live workspace identity, not to the poster
    /// snapshot that launched this page. A sport with no bundled photograph
    /// falls back to the event's deterministic generic artwork; a missing team
    /// keeps the caller-provided image so loading never flashes another asset.
    private var artName: String {
        guard feed.team(for: occurrence) != nil else { return initialArtName }
        return feed.scheduleArt(for: occurrence)
    }

    private var roster: [FeedMember] { feed.roster(for: occurrence) }
    /// The people holding a seat. The roster now also carries the queue, and
    /// the two belong in separate sections.
    private var seatedRoster: [FeedMember] { roster.filter { $0.status != .waitlisted } }
    /// The queue, in the order the server will promote from it.
    private var waitingRoster: [FeedMember] { feed.waitlistMembers(for: occurrence) }
    private var myRegistration: FeedMember? { feed.myRegistration(for: occurrence) }
    private var confirmedCount: Int { feed.registeredCount(for: occurrence) }
    private var waitingCount: Int { feed.waitlistCount(for: occurrence) }
    private var declinedResponses: [EventMemberResponseRecord] {
        feed.declinedResponses(for: occurrence)
    }
    /// Workspace sport is the source of truth for both the court drawing and
    /// football-only features such as ratings and positions.
    private var lineupSportStyle: LineupSportStyle {
        LineupSportStyle(sport: feed.team(for: occurrence)?.sport)
    }

    /// My own photo can still be only in memory — the upload lags the pick,
    /// and the roster's copy of it arrives a refresh later — so my row reads
    /// it straight from the profile rather than waiting for a URL.
    private func avatarData(for member: FeedMember) -> Data? {
        member.userId == feed.currentUserID ? feed.avatarData : nil
    }

    /// Where this player sits in the order people registered — the roster
    /// already arrives sorted by `joined_at`.
    private func seatNumber(of member: FeedMember) -> Int? {
        seatedRoster.firstIndex { $0.id == member.id }.map { $0 + 1 }
    }

    /// Nil only for a guest. A player can open their own sheet and read the
    /// anonymous group average; self-rating is prevented by the submitter.
    private func ratingLoader(for member: FeedMember) -> (@MainActor () async throws -> PlayerRatingSummary)? {
        guard lineupSportStyle.usesRatings, member.userId != nil else { return nil }
        return { try await feed.playerRating(for: member) }
    }

    /// Split out of `body`, which is too large for the type checker with it inline.
    private func playerSheet(for member: FeedMember) -> PlayerDetailsSheet {
        PlayerDetailsSheet(
            member: member,
            avatarImageData: avatarData(for: member),
            share: occurrence.price,
            seatNumber: seatNumber(of: member),
            // A player's share and payment state are organizer-only.
            showsPayment: feed.isCurrentTeamOwner,
            loadRating: ratingLoader(for: member),
            submitRating: ratingSubmitter(for: member),
            ratingSport: feed.currentRatingSport,
            registeredByLine: rosterSubtitle(for: member),
            // Only someone who still owes. A free exercise has nothing to
            // chase, whoever paid is not asked again, a guest or a manually
            // seated player has no account to notify, and nobody needs to be
            // reminded of their own share.
            onRemind: feed.isCurrentTeamOwner
                && member.userId.map { feed.unpaidPayers(for: occurrence).contains($0) } == true
                ? { await feed.remindPayment(member, on: occurrence) }
                : nil,
            // The organizer may remove anyone. A member may remove a guest
            // they added themselves, which is also what returns that seat's
            // share to their card.
            onRemove: feed.isCurrentTeamOwner
                || (member.isGuest && !member.isManual
                    && member.addedBy != nil
                    && member.addedBy == feed.currentUserID)
                ? { memberAwaitingRemoval = member }
                : nil
        )
    }

    private func ratingSubmitter(
        for member: FeedMember
    ) -> (@MainActor (PlayerRatingScores) async throws -> SubmitRatingResult)? {
        guard lineupSportStyle.usesRatings, feed.canRate(member) else { return nil }
        return { try await feed.submitPlayerRating($0, for: member) }
    }

    private var removalCandidateName: String {
        memberAwaitingRemoval?.name ?? String(localized: "اللاعب")
    }

    /// Who put this player on the list when it was not himself: «سجّله فلان»
    /// under a guest, «سجّله المشرف» under a typed-in seat. The store resolves
    /// it against this exercise's own group, and the seated list, the reserve
    /// list, the lineup list and the player sheet all read this one answer.
    private func rosterSubtitle(for member: FeedMember) -> String? {
        feed.registeredByLine(for: member, in: occurrence)
    }

    /// The reserve list's line. The first in the queue is told so, and a
    /// guest waiting there still says whose guest he is, the same as a seated
    /// one: the two facts share the line rather than one hiding the other.
    private func waitlistSubtitle(for member: FeedMember, at index: Int) -> String? {
        let registeredBy = rosterSubtitle(for: member)
        guard index == 0 else { return registeredBy }
        let next = String(localized: "التالي على الدور")
        return registeredBy.map { "\(next) · \($0)" } ?? next
    }

    private var detailCanvas: some View {
        GeometryReader { proxy in
            if usesPinnedHero(in: proxy.size) {
                pinnedHeroCanvas(proxy)
            } else {
            ZStack(alignment: .top) {
                Image(exerciseArt: artName)
                    .resizable().aspectRatio(contentMode: .fill)
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()

                // The same artwork, blurred, revealed only where the panel
                // is. Because both layers are the one photograph, the panel
                // edge dissolves as a change in focus rather than a veil
                // laid over the picture — and the mask is measured from the
                // panel's live position, so the frost travels with it.
                EventDetailFrostArtwork(artName: artName,
                    size: schedulePresentation?.artworkSize ?? proxy.size)
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    .mask(alignment: .top) {
                        EventDetailFrostMask(position: frostPosition,
                            lead: Self.panelFadeLead, fadeHeight: Self.panelFadeHeight)
                    }

                LinearGradient(stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.06), location: 0.26),
                    .init(color: .black.opacity(0.30), location: 0.55),
                    .init(color: .black.opacity(0.58), location: 1)
                ], startPoint: .top, endPoint: .bottom)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        // The window onto the untouched artwork. Everything
                        // after it travels with the panel.
                        Color.clear
                            .frame(height: Self.artworkWindow)
                            .contentShape(.rect)
                            .onTapGesture { schedulePresentation?.expand() }

                        contentPanel(sideInsets: schedulePresentation?.sideInsets ?? pageSafeArea)
                            .simultaneousGesture(TapGesture().onEnded { schedulePresentation?.expand() })
                            .frame(
                                minHeight: proxy.size.height - Self.artworkWindow,
                                alignment: .top
                            )
                    }
                    .padding(.bottom, schedulePresentation?.bottomInset ?? 0)
                }
                .scrollPosition($detailScrollPosition)
                // A compact date is a preview, never an independently
                // scrollable page. Its vertical gesture only opens it.
                .scrollDisabled(schedulePresentation.map { !$0.allowsContentScrolling } ?? false)
                .gesture(ScheduleCardOpeningGesture(
                    isEnabled: schedulePresentation?.isExpanded == false,
                    open: { schedulePresentation?.expand() }
                ))
                .scrollBounceBehavior(.always, axes: .vertical)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    // The card's global frame animates during expansion. Derive
                    // the panel edge solely from its local content offset so
                    // that animation cannot temporarily uncover sharp artwork.
                    let offset = geometry.contentOffset.y + geometry.contentInsets.top
                    return max(Self.panelFadeLead, Self.artworkWindow - offset)
                } action: { _, top in
                    // Follow scrolling directly; never inherit the card's
                    // expansion animation and animate the frost a second time.
                    var update = Transaction()
                    update.disablesAnimations = true
                    withTransaction(update) { frostPosition.top = top }
                }
                .onChange(of: schedulePresentation?.isExpanded) { _, isExpanded in
                    if isExpanded == false {
                        var reset = Transaction()
                        reset.disablesAnimations = true
                        withTransaction(reset) { detailScrollPosition.scrollTo(edge: .top) }
                    }
                }
                .onScrollPhaseChange { oldPhase, phase, context in
                    guard let presentation = schedulePresentation else { return }
                    let offset = context.geometry.contentOffset.y + context.geometry.contentInsets.top
                    switch phase {
                    case .tracking:
                        scheduleScrollSession.begin(expanded: presentation.isExpanded, offset: offset)
                    case .interacting:
                        // A short touch can go straight from idle to
                        // interacting without a separate tracking update.
                        if oldPhase != .tracking {
                            scheduleScrollSession.begin(expanded: presentation.isExpanded, offset: offset)
                        }
                        scheduleScrollSession.isDragging = true
                        if scheduleScrollSession.consumeCollapse(offset: offset) {
                            presentation.collapse()
                        }
                    case .idle, .decelerating, .animating:
                        scheduleScrollSession.isDragging = false
                    @unknown default: break
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top < -18
                } action: { _, pulledPastTop in
                    guard pulledPastTop,
                          scheduleScrollSession.consumeCollapse(offset: -19) else { return }
                    schedulePresentation?.collapse()
                }
            }
            }
        }
    }

    /// A collapsed schedule card is one of several on screen and keeps its
    /// floating buttons. A page drawn over this one (the exercise details or
    /// a lineup card) brings its own toolbar items, so these step aside.
    private var hostsChromeInVerticalBar: Bool {
        hasVerticalBar
            && schedulePresentation?.isExpanded != false
            && exerciseDetailsTeamID == nil
            && lineupCardPresentation == nil
    }

    private var closeButton: some View {
        Button {
            if let schedulePresentation { schedulePresentation.back() }
            else { dismiss() }
        } label: {
            Label(schedulePresentation?.isExpanded == true ? String(localized: "المواعيد") : String(localized: "إغلاق"), systemImage: "chevron.backward")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: TamrinControlMetrics.roundButton, height: TamrinControlMetrics.roundButton)
        }
        .accessibilityLabel(schedulePresentation?.isExpanded == true ? String(localized: "العودة للمواعيد") : String(localized: "إغلاق"))
    }

    private func openExerciseDetails() {
        guard let teamID = feed.teamID(for: occurrence) else {
            Haptics.error()
            return
        }
        feed.focusTeam(for: occurrence)
        schedulePresentation?.expand()
        Haptics.impact(.light)
        withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .smooth(duration: 0.36)) {
            exerciseDetailsTeamID = teamID
        }
    }

    /// Straight under the title in every layout of this page: it is the first
    /// thing the organizer should answer.
    private var joinRequestsBanner: some View {
        JoinRequestsBanner(feed: feed, teamID: feed.teamID(for: occurrence), action: openExerciseDetails)
    }

    private var exerciseDetailsButton: some View {
        Button(action: openExerciseDetails) {
            // A page of listed details, which is literally what opens:
            // the day and time, the pitch, the money, who is in it.
            //
            // Not «i», which in system language means "here is a note
            // about this screen" rather than "here is a page of its
            // particulars". And not a clipboard: in software that glyph
            // belongs to copy and paste before it belongs to anything a
            // coach carries.
            Label("تفاصيل التمرين", systemImage: "list.bullet.rectangle.portrait")
                .labelStyle(.iconOnly)
                .font(.system(size: 18, weight: .semibold))
                // The admin's cue that someone asked to join the group. On
                // the glyph only in the Duo toolbar; the floating button
                // wears it on its rim, where it is drawn.
                .attentionDot(hostsChromeInVerticalBar && feed.hasPendingJoinRequests(behind: occurrence))
                .frame(
                    width: TamrinControlMetrics.roundButton,
                    height: TamrinControlMetrics.roundButton
                )
        }
        .accessibilityLabel("تفاصيل التمرين")
        .accessibilityValue(
            feed.hasPendingJoinRequests(behind: occurrence) ? String(localized: "فيه طلبات انضمام تنتظرك") : ""
        )
        .accessibilityHint("يفتح قالب التمرين وأعضاءه وطرق الدفع")
        .disabled(feed.teamID(for: occurrence) == nil)
    }

    var body: some View {
        ZStack {
            detailCanvas
                .ignoresSafeArea()
        }
        // Read here, before the canvas ignores it: inside, every inset reads
        // zero. On iPhone Duo's cover screen this is where the camera and
        // vertical bar's side shows up.
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { pageSafeArea = $0 }
        .overlay(alignment: .topLeading) {
            if !hostsChromeInVerticalBar {
                closeButton
                    .buttonStyle(ExerciseChromeButtonStyle())
                    .padding(.horizontal, 20)
                    .padding(.top, 6 + (schedulePresentation?.topInset ?? 0))
            }
        }
        .overlay(alignment: .topTrailing) {
            if !hostsChromeInVerticalBar {
                exerciseDetailsButton
                    .buttonStyle(ExerciseChromeButtonStyle())
                    .attentionDotOnGlass(feed.hasPendingJoinRequests(behind: occurrence))
                    .padding(.horizontal, 20)
                    .padding(.top, 6 + (schedulePresentation?.topInset ?? 0))
            }
        }
        // On iPhone Duo's cover screen the system keeps navigation in a
        // vertical bar beside the camera. Floating buttons would sit under
        // the sensor housing, so the expanded page hands them to the toolbar
        // and the system places them in that bar.
        .toolbar {
            if hostsChromeInVerticalBar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .primaryAction) { exerciseDetailsButton }
            }
        }
        .watchesJoinRequests(feed: feed, teamID: feed.teamID(for: occurrence))
        .watchesMatchAward(award, endedAt: isHistorical && !occurrence.isCancelled
                           ? occurrence.effectiveEndAt : nil)
        .overlay(alignment: .top) {
            if let reminderToast {
                Label(reminderToast, systemImage: "checkmark.circle.fill")
                    .font(TamrinFont.font(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(TamrinTheme.floatingChrome.opacity(0.92), in: .capsule)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        // Wallet leaves the selected card crisp while the stack behind it
        // falls away. Blurring this whole tree also blurs SwiftUI's matched
        // source snapshot during the flight, so the destination page supplies
        // the soft backdrop while this tree only fades and darkens.
        .opacity(!lineupBackdropVisible || reduceMotion ? 1 : 0)
        .brightness(!lineupBackdropVisible || reduceMotion ? 0 : -0.08)
        .allowsHitTesting(lineupCardPresentation == nil && exerciseDetailsTeamID == nil)
        // Out of VoiceOver's reach as well, or it reads this page and the one
        // drawn over it as a single page.
        .accessibilityHidden(lineupCardPresentation != nil || exerciseDetailsTeamID != nil)
        .overlay {
            if let side = lineupCardPresentation {
                LineupTeamPage(
                    feed: feed,
                    occurrence: occurrence,
                    artName: artName,
                    side: side,
                    initialTeams: displayedLineup,
                    transitionSource: reduceMotion ? nil : side,
                    transitionNamespace: reduceMotion ? nil : lineupZoom,
                    heroExpanded: lineupCardExpanded,
                    backdropVisible: lineupBackdropVisible,
                    detailsVisible: lineupDetailsVisible,
                    interactionEnabled: lineupCardSettled,
                    onTransitionReady: { startLineupCardTransition(for: side) },
                    onRequestClose: closeLineupCard
                ) { plan in
                    finishLineup(with: plan)
                }
                .opacity(reduceMotion ? (lineupDetailsVisible ? 1 : 0) : 1)
                .zIndex(100)
            }
        }
        .overlay {
            // This outer reader keeps the host's safe-area frame. The moving
            // page inside expands to the physical display, but can still use
            // the outer frame's global top edge to place its header correctly.
            GeometryReader { hostProxy in
                GeometryReader { proxy in
                    // The page moves on the screen's physical x-axis. Keeping this
                    // wrapper LTR prevents SwiftUI from mirroring the offset under
                    // the app's Arabic layout; the page restores RTL for its own
                    // content below.
                    ZStack(alignment: .leading) {
                        if let teamID = exerciseDetailsTeamID {
                            ZStack {
                                Rectangle()
                                    .fill(.ultraThinMaterial)
                                    .ignoresSafeArea()

                                Color.black.opacity(0.3)
                                    .ignoresSafeArea()

                                ExerciseDetailsOverlayPage(
                                    feed: feed,
                                    occurrence: occurrence,
                                    teamID: teamID,
                                    screenTopInset: max(hostProxy.frame(in: .global).minY, 0),
                                    screenSideInsets: schedulePresentation?.sideInsets ?? pageSafeArea,
                                    onLeave: {
                                        exerciseDetailsTeamID = nil
                                        dismiss()
                                    }
                                ) {
                                    withAnimation(reduceMotion
                                                  ? .easeOut(duration: 0.18)
                                                  : .smooth(duration: 0.36)) {
                                        exerciseDetailsTeamID = nil
                                    }
                                }
                            }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            // Clip before the transition so every moving frame
                            // already carries the iPhone's own rounded silhouette.
                            .clipShape(
                                ConcentricRectangle(
                                    corners: .concentric,
                                    isUniform: true
                                )
                            )
                            .environment(\.colorScheme, .dark)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .offset(
                                        // Enter from the trailing side, where the
                                        // details button sits: physical left in
                                        // Arabic, right in English.
                                        x: (AppLanguage.isArabic ? -1 : 1) * max(proxy.size.width, 1),
                                        y: 0
                                    )
                            )
                            .zIndex(200)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .environment(\.layoutDirection, .leftToRight)
                }
                // The host detail view is laid out inside the safe area. Expand
                // this presented page to the physical screen before clipping it,
                // so its rounded moving silhouette follows the device itself
                // instead of looking like a sheet cropped below the status bar.
                .ignoresSafeArea(.container)
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .colorScheme(.dark)
        .onChange(of: exerciseDetailsTeamID != nil || lineupCardPresentation != nil) { _, hidden in
            schedulePresentation?.setChromeHidden(hidden)
        }
        // A task and not a timer publisher: one made here is made again with
        // every redraw, which restarts its thirty seconds, so a page that
        // redraws more often than that never saw the time move.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                scheduleClock = .now
            }
        }
        .sheet(isPresented: $showWithdrawConfirm) {
            MemberDeclineSheet(refundNotice: refundNoticeForWithdrawal) { reasonCode, reasonText in
                let outcome = await feed.decline(
                    occurrence,
                    reasonCode: reasonCode,
                    reasonText: reasonText
                )
                if case .failure(let message) = outcome {
                    throw NSError(
                        domain: "EventDetailView.Decline",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )
                }
                Haptics.success()
            }
        }
        .sheet(isPresented: $showRegisterFlow) {
            JoinSessionSheet(feed: feed, occurrence: occurrence)
        }
        .sheet(isPresented: $showCompanionSheet) {
            ManualParticipantSheet(
                isPaid: false,
                title: String(localized: "سجّل معك أحد"),
                subtitle: String(localized: "أضف لاعبًا يحضر معك في هذا الموعد"),
                footnote: String(localized: "يحجز له مقعدًا في هذا الموعد فقط، ولا يحتاج حساب في التطبيق.")
            ) { name in
                await addCompanion(named: name)
            }
        }
        .sheet(isPresented: $showPaymentReview, onDismiss: {
            guard completedOverduePayment else { return }
            onOverduePaymentCompleted?(initialOccurrence)
            dismiss()
        }) {
            RegistrationFlowSheet(
                feed: feed,
                occurrence: occurrence,
                artName: artName,
                reviewOnly: true,
                onSuccessDismiss: initialOccurrence.isPast() ? {
                    completedOverduePayment = true
                } : nil
            )
        }
        .sheet(isPresented: $showCardSheet) {
            CardPaymentSheet(eventId: occurrence.id, eventName: occurrence.title) {
                Task { await feed.markCardPaid(for: occurrence) }
            }
        }
        .task {
            await feed.reloadOccurrence(occurrence.id)
            await feed.reloadRoster(occurrence.id)
            // «سجّله فلان» needs the group's member list, which Home's one
            // request does not bring. Asked for only when a guest here has
            // nobody to name him.
            await feed.loadRegistrarNamesIfNeeded(for: occurrence)
            await feed.reloadMemberResponses(occurrence.id)
            await feed.loadMapLink(for: occurrence.id)
            // Once, to the organizer, on the first workout of theirs they open.
            if feed.isCurrentTeamOwner, !isHistorical, !RegistrationSettingsOnboarding.hasSeen {
                showRegistrationSettingsOnboarding = true
            }
            #if DEBUG
            if initiallyShowsGuestOnlyRegistration,
               !handledInitialRegistration,
               !feed.isCurrentTeamOwner,
               [.available, .declined].contains(feed.participationState(for: occurrence)),
               !isHistorical,
               !occurrence.isCancelled {
                handledInitialRegistration = true
                await Task.yield()
                showRegisterFlow = true
                return
            }
            if initiallyShowsGuestRegistration,
               !handledInitialRegistration,
               !feed.isCurrentTeamOwner,
               feed.participationState(for: occurrence) == .registered
                 || feed.participationState(for: occurrence) == .awaitingPayment,
               !isHistorical,
               !occurrence.isCancelled {
                handledInitialRegistration = true
                await Task.yield()
                showCompanionSheet = true
                return
            }
            #endif
            guard initiallyShowsRegistration,
                  !handledInitialRegistration,
                  !feed.isCurrentTeamOwner,
                  !occurrence.isCancelled else { return }
            handledInitialRegistration = true
            if isHistorical {
                // Roster refresh above can reveal that this payment was
                // already declared on another device after Home built its
                // card. Use the reconciled state instead of reopening a stale
                // payment flow from the immutable launch value.
                if showsOverduePaymentAction {
                    await Task.yield()
                    showPaymentReview = true
                }
                return
            }
            let state = feed.participationState(for: occurrence)
            if state == .available || state == .declined {
                await Task.yield()
                showRegisterFlow = true
            }
        }
        .alert("القطة ما وصلت؟", isPresented: Binding(
            get: { memberAwaitingRejection != nil },
            set: { if !$0 { memberAwaitingRejection = nil } }
        )) {
            Button("القطة ما وصلت") {
                if let member = memberAwaitingRejection {
                    rejectPayment(member)
                }
                memberAwaitingRejection = nil
            }
            Button("تراجع", role: .cancel) { memberAwaitingRejection = nil }
        } message: {
            Text(
                "سيصله تنبيه بأن القطة ما وصلت، ويظهر له زر دفع القطة مجددًا. يبقى مكانه ومقاعد ضيوفه محفوظة."
            )
        }
        .fullScreenCover(isPresented: $showDeclinedResponses) {
            DeclinedResponsesPage(
                responses: declinedResponses,
                reasonDisplay: declineReasonDisplay(for:)
            )
            .verticalBarHost()
            // A cover is opaque by default. Clearing it is what lets the page
            // sit over the exercise artwork as a blurred, dimmed overlay.
            //
            // The material must be resolved in the dark scheme: a presentation
            // background does not inherit the detail screen's `.colorScheme`,
            // and the light variant turns the blur into a near-white sheet that
            // the page's white text disappears into.
            .presentationBackground {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color.black.opacity(0.3)
                }
                .environment(\.colorScheme, .dark)
            }
        }
        .sheet(isPresented: $showExerciseSettings) {
            ExerciseSettingsSheet(feed: feed, occurrence: occurrence)
        }
        // On a view of its own: this page already carries many presentations.
        // Half height, since three short cards do not need the whole screen.
        // Swiping it away counts as seen, the same as «تخطٍ».
        .background {
            Color.clear
                .sheet(isPresented: $showRegistrationSettingsOnboarding, onDismiss: {
                    RegistrationSettingsOnboarding.markSeen()
                }) {
                    RegistrationSettingsOnboardingSheet {
                        showRegistrationSettingsOnboarding = false
                    }
                    .sheetDetents([.medium])
                    .presentationDragIndicator(.visible)
                }
        }
        .task(id: occurrence.registrationOpensAt) {
            // Flip the page the second registration opens, not on the next
            // half-minute tick.
            guard let opensAt = occurrence.registrationOpensAt, opensAt > .now else { return }
            try? await Task.sleep(for: .seconds(opensAt.timeIntervalSinceNow + 0.2))
            guard !Task.isCancelled else { return }
            scheduleClock = .now
        }
        .fullScreenCover(item: $lineupCoverPresentation) { source in
            LineupFlowView(feed: feed, occurrence: occurrence, artName: artName) { plan in
                finishLineup(with: plan)
            }
            .navigationTransition(.zoom(sourceID: source, in: lineupZoom))
        }
        .task {
            // The lineup is a request now, so this reads it rather than a
            // defaults key. A member gets nil until the organizer publishes.
            if !occurrence.isCancelled, lineupPlan == nil {
                lineupPlan = await LineupStore.load(eventID: occurrence.id)
                if lineupPlan != nil { await feed.loadLineupTalk(for: occurrence) }
            }
        }
        .onDisappear {
            lineupTransitionTask?.cancel()
        }
        .sheet(isPresented: $showMemberReminder) {
            MemberReminderSheet { kind in
                let outcome = await feed.remindMembers(kind, on: occurrence)
                switch outcome {
                case .sent(let message):
                    showReminderToast(message)
                    return message
                case .failure(let message):
                    throw NSError(
                        domain: "EventDetailView.MemberReminder",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )
                }
            }
        }
        .sheet(isPresented: $showPaymentRequest) {
            PaymentRequestSheet(
                recipients: feed.unpaidPayers(for: occurrence).count,
                everyonePaid: feed.hasOtherPayers(for: occurrence),
                share: occurrence.price
            ) {
                switch await feed.remindMembers(.payment, on: occurrence) {
                case .sent(let message):
                    showReminderToast(message)
                    return nil
                case .failure(let message):
                    return message
                }
            }
        }
        .sheet(isPresented: $showManualAdd) {
            ManualParticipantSheet(isPaid: occurrence.price > 0) { name in
                let outcome = await feed.addManualParticipant(named: name, to: occurrence)
                if case .failure(let message) = outcome { return message }
                return nil
            }
        }
        .sheet(item: $memberInDetails) { member in playerSheet(for: member) }
        .alert("إزالة اللاعب؟", isPresented: Binding(
            get: { memberAwaitingRemoval != nil },
            set: { if !$0 { memberAwaitingRemoval = nil } }
        )) {
            Button("إزالة", role: .destructive) {
                if let member = memberAwaitingRemoval {
                    removeParticipant(member)
                }
                memberAwaitingRemoval = nil
            }
            Button("تراجع", role: .cancel) { memberAwaitingRemoval = nil }
        } message: {
            Text(removalAlertMessage)
        }
        .alert("تعذر إكمال العملية", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("حسنًا", role: .cancel) { actionErrorMessage = nil }
        } message: {
            Text(actionErrorMessage ?? "")
                .font(TamrinFont.body)
        }
    }

    /// How much artwork stays sharp above the panel.
    private static let artworkWindow: CGFloat = 300
    /// The stretch over which the panel's frost dissolves in from the artwork.
    private static let panelFadeHeight: CGFloat = 150
    /// How far above the panel's edge that dissolve begins.
    private static let panelFadeLead: CGFloat = 60

    /// Everything the organizer reads or acts on lives in one container, and
    /// the blur is that container's own background rather than a band painted
    /// on the screen. Add rows or scroll and the frosted surface travels with
    /// them, so no card is ever left sitting on bare artwork.
    /// iPhone Duo's inner screen is wide enough for the page to stop being a
    /// stretched phone page: the session and its actions on one side, the
    /// people in it on the other. A collapsed schedule card is a preview and
    /// stays a single column.
    private var usesTwoColumns: Bool {
        horizontalSizeClass == .regular && schedulePresentation?.isExpanded != false
    }

    /// The artwork runs edge to edge, but the panel keeps the screen's side
    /// insets: on iPhone Duo's cover screen the vertical bar sits along one
    /// side, and without them the cards slide under it and lose the even
    /// margins they have on any other phone. Zero on an upright iPhone.
    private func contentPanel(sideInsets: EdgeInsets) -> some View {
        Group {
            if usesTwoColumns {
                VStack(alignment: .leading, spacing: 14) {
                    heroTitle
                        .padding(.bottom, 6)
                    joinRequestsBanner

                    // Both sides at full size, next to each other: the inner
                    // screen has room for the whole answer at once.
                    if showsLineup {
                        lineupSection(sideBySide: true)
                    }

                    twoColumns
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    summaryColumn
                    listColumn
                }
            }
        }
        .animation(.smooth(duration: 0.35), value: pendingOpening)
        .padding(.horizontal, 20)
        .padding(.leading, sideInsets.leading)
        .padding(.trailing, sideInsets.trailing)
        .padding(.top, 26)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Unfolded iPhone Duo held sideways, or any wide landscape window: the
    /// session stays pinned on the reading side like an album in Music, and
    /// only the people in it scroll beside it.
    private func usesPinnedHero(in size: CGSize) -> Bool {
        horizontalSizeClass == .regular
            && size.width > size.height
            && schedulePresentation?.isExpanded != false
    }

    private func pinnedHeroCanvas(_ proxy: GeometryProxy) -> some View {
        let insets = schedulePresentation?.sideInsets ?? pageSafeArea
        let top = schedulePresentation?.topInset ?? pageSafeArea.top
        let bottom = schedulePresentation?.bottomInset ?? pageSafeArea.bottom
        // The list is the narrower side: rows are short, the picture is not.
        let listWidth = min(max(proxy.size.width * 0.39, 360), 490)
        let heroWidth = proxy.size.width - listWidth
        let heroSize = CGSize(width: heroWidth, height: proxy.size.height)
        // The picture keeps to its own side: it dissolves across the open
        // gap between the list and the title block, and only its last breath
        // reaches under the list.
        let overlap: CGFloat = 40
        let artSize = CGSize(width: heroWidth + overlap, height: proxy.size.height)
        let fadeStart = max(heroWidth - min(heroWidth * 0.5, 460), 0) / artSize.width
        return ZStack(alignment: .leading) {
            // One frosted photograph under the whole page, so the two panes
            // read as one page rather than a picture beside a form.
            EventDetailFrostArtwork(artName: artName, size: proxy.size)
                .frame(width: proxy.size.width, height: proxy.size.height).clipped()

            // The sharp picture on the reading side, dissolving into that
            // frost sideways under the list and downward under the title.
            Image(exerciseArt: artName)
                .resizable().aspectRatio(contentMode: .fill)
                .frame(width: artSize.width, height: artSize.height).clipped()
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: fadeStart),
                        .init(color: .black.opacity(0.75), location: fadeStart + (1 - fadeStart) * 0.3),
                        .init(color: .black.opacity(0.4), location: fadeStart + (1 - fadeStart) * 0.6),
                        .init(color: .black.opacity(0.12), location: fadeStart + (1 - fadeStart) * 0.85),
                        .init(color: .clear, location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .mask {
                    LinearGradient(stops: [
                        .init(color: .black, location: 0.38),
                        .init(color: .clear, location: 0.74)
                    ], startPoint: .top, endPoint: .bottom)
                }

            // Darker where there is text: the top edge, the title, the list.
            LinearGradient(stops: [
                .init(color: .black.opacity(0.28), location: 0),
                .init(color: .clear, location: 0.22),
                .init(color: .clear, location: 0.45),
                .init(color: .black.opacity(0.5), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: fadeStart * artSize.width / proxy.size.width),
                .init(color: .black.opacity(0.38), location: min(artSize.width / proxy.size.width, 1))
            ], startPoint: .leading, endPoint: .trailing)
            .allowsHitTesting(false)

            HStack(spacing: 0) {
                pinnedHero(size: heroSize, leadingInset: insets.leading, top: top, bottom: bottom)
                    .frame(width: heroWidth, height: proxy.size.height)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        pinnedDetails
                    }
                    .environment(\.compactRows, true)
                    .animation(.smooth(duration: 0.35), value: pendingOpening)
                    .padding(.horizontal, 20)
                    .padding(.trailing, insets.trailing)
                    // The clock, the camera and the floating buttons all sit
                    // over the picture on the other side, so this side is
                    // free to the top edge of the glass.
                    .padding(.top, 20)
                    .padding(.bottom, bottom + 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDisabled(schedulePresentation.map { !$0.allowsContentScrolling } ?? false)
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .frame(width: listWidth)
            }
        }
        .frame(width: proxy.size.width, height: proxy.size.height)
    }

    /// The artwork as it is, the title and time over its lower part, and what
    /// this person can do. It never scrolls: only a very large text size that
    /// cannot fit lets it.
    private func pinnedHero(size: CGSize, leadingInset: CGFloat, top: CGFloat, bottom: CGFloat) -> some View {
        let content = VStack(alignment: .leading, spacing: 14) {
            heroTitle.padding(.bottom, 6)
            joinRequestsBanner
            statusAction
            actionTilesRow
        }
        // A wide hero keeps the title and its buttons at a readable measure,
        // centred under the picture, instead of stretching tiles edge to edge.
        // Against the outer edge of the glass, past the safe area: the clock
        // and camera are at the top of this edge, never down here. What is
        // left between it and the list is the picture's room to dissolve.
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.bottom, bottom + 24)

        // The picture and its dissolve are painted by the canvas underneath,
        // across both panes; this side only carries what sits on it.
        return ZStack(alignment: .bottom) {
            Color.clear

            ViewThatFits(in: .vertical) {
                content
                ScrollView(showsIndicators: false) { content.padding(.top, top + 70) }
                    .defaultScrollAnchor(.bottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(.rect)
    }

    /// Everything beside the pinned hero, in the order the page reads.
    @ViewBuilder
    private var pinnedDetails: some View {
        if isHistorical, !occurrence.isCancelled {
            MatchAwardEntryView(entry: award, artName: artName,
                                endedAt: occurrence.effectiveEndAt,
                                workspaceID: feed.teamID(for: occurrence),
                                roster: roster)
        }
        if hasDirections { directionsButton }
        if pendingOpening == nil || feed.isCurrentTeamOwner {
            progressPanel
        }
        // The phone is open: both sides face each other, like the board.
        if showsLineup {
            lineupSection(sideBySide: true)
        }
        if let opensAt = pendingOpening {
            RegistrationCountdownPanel(
                opensAt: opensAt,
                isOpening: isOpeningRegistration,
                onOpenNow: openNowAction
            )
            .padding(.top, 8)
            .transition(.blurReplace)
        }
        listColumn
    }

    private var twoColumns: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                summaryColumn
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 14) {
                listColumn
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var summaryColumn: some View {
        // In two columns the title spans both, above them.
        if !usesTwoColumns {
            heroTitle
                .padding(.bottom, 6)
            joinRequestsBanner
        }

        // First thing on a finished match, while there is something to do:
        // nominating, voting and the result are what people come back for.
        if isHistorical, !occurrence.isCancelled {
            MatchAwardEntryView(entry: award, artName: artName,
                                endedAt: occurrence.effectiveEndAt,
                                workspaceID: feed.teamID(for: occurrence),
                                roster: roster)
        }

        statusAction
        actionTilesRow

        // Full width under the tiles, and titled with the venue itself when
        // we know its name: getting there is one destination, not a choice
        // among three, and the pitch's name says more than "الاتجاهات".
        if hasDirections { directionsButton }

        // Nobody can register yet, so a member has no count to read.
        if pendingOpening == nil || feed.isCurrentTeamOwner {
            progressPanel
        }

        // Between the count and the names: the split is what the organizer
        // does once he knows how many showed up, and before he reads the
        // list person by person.
        if showsLineup, !usesTwoColumns {
            lineupSection(sideBySide: false)
        }

        // Until registration opens, the time left stands where the list
        // will be. The organizer keeps the list under it.
        if let opensAt = pendingOpening {
            RegistrationCountdownPanel(
                opensAt: opensAt,
                isOpening: isOpeningRegistration,
                onOpenNow: openNowAction
            )
            .padding(.top, 8)
            .transition(.blurReplace)
        }
    }

    /// The one thing this person does here: register, pay, or read why not.
    @ViewBuilder
    private var statusAction: some View {
        if occurrence.isCancelled {
            cancellationPanel
        } else if showsOverduePaymentAction {
            overduePaymentCTA
        } else if isHistorical {
            historicalStatusPanel
        } else if !feed.isCurrentTeamOwner {
            participationCTA
        }
    }

    /// One row of square tiles rather than a wall of full-width rows.
    /// Whichever tiles apply share the width between them.
    @ViewBuilder
    private var actionTilesRow: some View {
        if actionTileCount > 0 {
            HStack(spacing: 10) {
                if !declinedResponses.isEmpty { declinedResponsesButton }
                if canRemindMembers { remindMembersButton }
                if canRequestPayment {
                    PaymentRequestTile(lastSentAt: occurrence.paymentReminderSentAt) { showPaymentRequest = true }
                }
                if canShareJoinLink { shareButton }
                if canEditSettings { settingsButton }
            }
            // Four to a row makes each tile narrow, and the full card
            // radius turns them into near-circles; three keep the card's.
            .environment(\.actionTileCornerRadius, actionTileCount >= 4 ? 18 : TamrinCard.cornerRadius)
        }
    }

    @ViewBuilder
    private var listColumn: some View {
        if pendingOpening == nil || feed.isCurrentTeamOwner {
            registrationRequestsSection

            Text("القائمة")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 8)
                .padding(.horizontal, 4)

            // Above the names, not after them: the organizer reaches it
            // without scrolling past a full roster.
            if canRegisterManually {
                manualAddButton
            }

            rosterRows

            waitlistSection
        }
    }

    /// Transparent above the panel, then a long dissolve into full frost. The
    /// ramp starts a little before the panel's top edge so the title is already
    /// sitting on softened artwork, exactly as it did when the mask was pinned
    /// to the screen.
    private var heroTitle: some View {
        VStack(spacing: 7) {
            if occurrence.isCancelled {
                Text("هذا الموعد متخطّى")
                    .font(TamrinFont.font(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(.red.opacity(0.85), in: .capsule)
            }
            Text(occurrence.title)
                .font(TamrinFont.font(size: 30, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
            Text("يوم \(occurrence.startAt.arabicDay)، الساعة \(occurrence.startAt.arabicTime)")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var cancellationPanel: some View {
        if let reason = cancellationReasonDisplay {
            VStack(alignment: .leading, spacing: 8) {
                Label("سبب التخطي", systemImage: "info.circle.fill")
                    .font(TamrinFont.font(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Text(reason)
                    .font(TamrinFont.font(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.76))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .tamrinGlassCard()
        } else {
            Text("موعد هذا الأسبوع متخطّى، وتستمر المواعيد القادمة كالمعتاد.")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .tamrinGlassCard()
        }
    }

    private var cancellationReasonDisplay: String? {
        let custom = occurrence.cancellationReasonText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom, !custom.isEmpty { return custom }
        switch occurrence.cancellationReasonCode {
        case "weather": return String(localized: "ظرف الطقس")
        case "match_or_event_conflict": return String(localized: "تعارض مع مباراة أو حدث مهم")
        case "low_attendance": return String(localized: "قلة العدد")
        case "occasion": return String(localized: "وجود مناسبة")
        case "other": return String(localized: "سبب آخر")
        default: return nil
        }
    }

    private var isHistorical: Bool {
        occurrence.isPast(relativeTo: scheduleClock)
    }

    /// The API metadata keeps the payment door open after the clock has ended.
    /// Once declaration succeeds the roster becomes payment-pending before the
    /// success sheet is dismissed, so the old detail settles back to read-only.
    private var showsOverduePaymentAction: Bool {
        guard isHistorical,
              !occurrence.isCancelled,
              !feed.isCurrentTeamOwner else { return false }
        let paymentRows = roster.filter { $0.paymentOwnerId == feed.currentUserID }
        if paymentRows.contains(where: { $0.status == .awaitingPayment }) {
            return true
        }
        if paymentRows.contains(where: { $0.status == .paymentPending }) {
            return false
        }
        if !paymentRows.isEmpty { return false }
        // Before the roster arrives, the server-computed occurrence flag is
        // authoritative. This also covers a standalone guest debt where the
        // payer never reserved a self seat.
        return occurrence.requiresPaymentAction
    }

    /// Apple Pay answered. Authorized is not paid: only verify-payment on the
    /// server decides whether the money is captured and the seat confirmed.
    private func handleApplePay(_ outcome: CardPaymentOutcome, quote: CardPaymentQuote) {
        switch outcome {
        case .cancelled:
            break
        case .failed(let message):
            Haptics.error()
            actionErrorMessage = message
        case .authorized(let moyasarPaymentId):
            isConfirmingPayment = true
            Task {
                defer { isConfirmingPayment = false }
                do {
                    let verdict = try await MoyasarPaymentService.shared.verifyUntilSettled(
                        paymentId: quote.paymentId,
                        moyasarPaymentId: moyasarPaymentId
                    )
                    switch verdict {
                    case .paid:
                        Haptics.success()
                        // Awaited, because the roster reload is what turns this
                        // member's status to registered and brings the paid
                        // badge in; the spinner holds until it has.
                        await feed.markCardPaid(for: occurrence)
                        // A past workout's debt was the only reason this screen
                        // was open. The transfer path closes it on success, so
                        // paying by card does the same.
                        if isHistorical { dismiss() }
                    case .processing:
                        actionErrorMessage = String(localized: "تأخر التحقق من الدفع. سيتأكد مقعدك تلقائيًا عند وصول التأكيد.")
                    case .failed(let reason):
                        Haptics.error()
                        actionErrorMessage = reason == "amount" || reason == "recipient"
                            ? String(localized: "تعذر التحقق من الدفع. لم يُخصم أي مبلغ.")
                            : String(localized: "لم تنجح عملية الدفع.")
                    }
                } catch {
                    actionErrorMessage = ServerErrorMessage.arabic(for: error)
                }
            }
        }
    }

    /// The refund rule, stated before the slide rather than discovered after
    /// it. Which branch applies to a given person is the server's call at the
    /// moment they withdraw; this only promises what the rule is.
    /// Removing a guest you paid for returns their share, so the alert says so
    /// rather than leaving it to be noticed on a bank statement.
    private var removalAlertMessage: String {
        let name = removalCandidateName
        let base = String(localized: "سيُزال \(name) من قائمة «\(occurrence.title)» ويتحرر مقعده.")
        guard !feed.isCurrentTeamOwner, occurrence.price > 0,
              Date.now < occurrence.startAt else { return base }
        return base + " " + String(localized: "وما دفعته عنه بالبطاقة يُسترجع إليها.")
    }

    private var refundNoticeForWithdrawal: String? {
        guard occurrence.price > 0 else { return nil }
        return Date.now >= occurrence.startAt
            ? String(localized: "بدأ التمرين، فلن يُسترجع المبلغ.")
            : String(localized: "ما دفعته بالبطاقة يُسترجع إليها. التحويل البنكي يُرتَّب مع المشرف.")
    }

    /// Nothing is asked of the server until the member taps pay. Asking creates
    /// a pending payment, which is a write, and opening a workout to look at it
    /// should not make one. The server prices the member's own seat plus every
    /// unpaid guest they added, then this routes on its answer: Apple Pay when
    /// the device has it, the card form when it does not, and the manual
    /// transfer when this workspace takes no cards at all.
    private func beginPayment() {
        guard !isLoadingQuote, !isConfirmingPayment else { return }
        Haptics.impact(.light)
        guard CardPayments.isEnabled else {
            showPaymentReview = true
            return
        }
        isLoadingQuote = true
        Task {
            defer { isLoadingQuote = false }
            do {
                switch try await MoyasarPaymentService.shared.startPayment(eventId: occurrence.id) {
                case .ready(let quote):
                    if ApplePayButton.isAvailable {
                        ApplePayButton.present(quote: quote, eventName: occurrence.title) { outcome in
                            handleApplePay(outcome, quote: quote)
                        }
                    } else {
                        showCardSheet = true
                    }
                case .recipientNotOnboarded:
                    showPaymentReview = true
                case .alreadyPaid:
                    await feed.markCardPaid(for: occurrence)
                case .nothingDue, .freeEvent:
                    await feed.reloadRoster(occurrence.id)
                case .eventClosed:
                    Haptics.error()
                    actionErrorMessage = String(localized: "أُغلق التسجيل لهذا الموعد.")
                }
            } catch {
                Haptics.error()
                actionErrorMessage = ServerErrorMessage.arabic(for: error)
            }
        }
    }

    private var overduePaymentCTA: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("باقي دفع القطة", systemImage: "banknote.fill")
                .font(TamrinFont.font(size: 15, weight: .bold))
                .foregroundStyle(.white)

            Text("انتهى الموعد، وتقدر تسدد قطتك الآن قبل الانتقال للموعد القادم.")
                .font(TamrinFont.font(size: 13, weight: .regular))
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)

            // The same control as a live workout: a debt from last week is
            // still paid in one tap.
            payControl
        }
        .padding(16)
        .tamrinGlassCard()
    }

    /// The one pay control, shared by a live workout and a past one still owed.
    /// Spinner while the server prices the seats or confirms a payment; the
    /// system Apple Pay button when the device has it; otherwise a plain button
    /// that routes to the card form or the transfer, whichever the workspace takes.
    /// Guests this member brought, each removable in one tap. Before this the
    /// only way to remove one was to find their card in the roster and open its
    /// details. Tapping minus goes through the same confirmation and removal as
    /// that sheet, so a guest paid for by card gets their share back before the
    /// workout starts. The server refuses once it has ended, so the buttons go
    /// with it rather than offering something that cannot work.
    @ViewBuilder
    private var myGuestsSection: some View {
        let myGuests = roster.filter {
            $0.isGuest && !$0.isManual && $0.addedBy != nil && $0.addedBy == feed.currentUserID
        }
        if !myGuests.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("ضيوفك")
                    .font(TamrinFont.font(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                ForEach(myGuests) { guest in
                    HStack(spacing: 8) {
                        Text(guest.name)
                            .font(TamrinFont.font(size: 15, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(.white.opacity(0.08), in: .capsule)

                        if !isHistorical {
                            // The same red minus the add-guest sheet uses to drop
                            // a name, so removing reads the same everywhere.
                            Button {
                                Haptics.impact(.light)
                                memberAwaitingRemoval = guest
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.red)
                                    .frame(width: 40, height: 40)
                                    .background(.red.opacity(0.12), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .disabled(removalInFlight != nil)
                            .accessibilityLabel("إزالة \(guest.name)")
                        }
                    }
                }
            }
        }
    }

    /// Whether this member owes anything here: their own seat, or any guest
    /// they brought. Their own status alone is not enough. Paying confirms
    /// their seat, so a guest added afterwards would owe money with no pay
    /// button in sight, under a badge saying everything was paid. The
    /// past-workout card already counts guests this way.
    private func owesPayment(for mine: FeedMember) -> Bool {
        mine.status == .awaitingPayment
            || roster.contains {
                $0.paymentOwnerId == feed.currentUserID && $0.status == .awaitingPayment
            }
    }

    @ViewBuilder
    private var payControl: some View {
        if isLoadingQuote || isConfirmingPayment {
            // Same height as the button it stands in for, so nothing jumps.
            ProgressView()
                .controlSize(.regular)
                .tint(.white)
                .frame(maxWidth: .infinity)
                .frame(height: TamrinControlMetrics.glassActionHeight)
                .accessibilityLabel(isConfirmingPayment ? "نتحقق من الدفع" : "جارٍ تجهيز الدفع")
        } else if CardPayments.isEnabled, ApplePayButton.isAvailable {
            // Apple requires the control that starts a payment to be their own
            // button, and that is also what puts the Apple mark on it.
            ApplePayButton { beginPayment() }
                .accessibilityHint("يجهّز الدفع ثم يفتح Apple Pay")
        } else {
            Button {
                beginPayment()
            } label: {
                Label("دفع القطة", systemImage: "banknote.fill")
                    .font(TamrinFont.font(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: TamrinControlMetrics.glassActionHeight)
                    .contentShape(.capsule)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            // Banknote green rather than the app's lime: this is the one button
            // in the app that moves money, and it should read as money.
            .tint(Self.moneyGreen)
            .accessibilityHint("يجهّز الدفع ويفتح وسيلة الدفع المتاحة")
        }
    }

    private var historicalStatusPanel: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))

            VStack(alignment: .leading, spacing: 2) {
                Text("تمرين سابق")
                    .font(TamrinFont.font(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Text("انتهى التسجيل والتعديل لهذا الموعد")
                    .font(TamrinFont.font(size: 13, weight: .regular))
                    .foregroundStyle(.white.opacity(0.62))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .tamrinGlassCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var participationCTA: some View {
        if feed.participationState(for: occurrence) == .unavailable {
            Button {
                Task { await feed.reloadRoster(occurrence.id) }
            } label: {
                Label("تعذر التحقق من تسجيلك. حاول مجددًا", systemImage: "arrow.clockwise")
                    .font(TamrinFont.font(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: TamrinControlMetrics.glassActionHeight)
                    .contentShape(.capsule)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
        } else if let mine = myRegistration {
            if mine.status == .paymentPending {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("بانتظار تأكيد الدفع")
                            .font(TamrinFont.font(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Button {
                            showPaymentReview = true
                        } label: {
                            Label("مراجعة التفاصيل", systemImage: "doc.text.magnifyingglass")
                                .font(TamrinFont.font(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(.white.opacity(0.13), in: .capsule)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showWithdrawConfirm = true
                        } label: {
                            Text("إلغاء الطلب")
                                .font(TamrinFont.font(size: 13, weight: .bold))
                                .foregroundStyle(.red.opacity(0.95))
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(.red.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .tamrinGlassCard()
            } else {
                VStack(spacing: 10) {
                    if owesPayment(for: mine), occurrence.price > 0 {
                        payControl
                    }

                    if mine.status == .paymentPending, occurrence.price > 0 {
                        paymentStateRow(
                            title: String(localized: "بانتظار تأكيد وصول القطة"),
                            systemImage: "hourglass",
                            tint: .orange
                        )
                    }

                    if mine.status == .registered, !owesPayment(for: mine), occurrence.price > 0 {
                        paymentStateRow(
                            title: String(localized: "القطة مدفوعة"),
                            systemImage: "checkmark.seal.fill",
                            tint: Self.moneyGreen
                        )
                    }

                    myGuestsSection

                    if mine.status == .registered || mine.status == .awaitingPayment,
                       occurrence.isPublished,
                       !occurrence.isCancelled,
                       occurrence.registrationSettings.guestsAllowed,
                       occurrence.registrationSettings.approvalMode == .auto {
                        Button {
                            Haptics.impact(.medium)
                            showCompanionSheet = true
                        } label: {
                            // The quiet glass capsule, not the filled one:
                            // adding guests is a secondary action beside the
                            // registration state above it.
                            Label("سجّل معك أحد", systemImage: "person.badge.plus")
                                .font(TamrinFont.font(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: TamrinControlMetrics.glassActionHeight)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)
                        .accessibilityLabel("إضافة لاعبين معك")
                        .accessibilityHint("يفتح تسجيل ضيوف جدد دون تغيير تسجيلك")
                    }

                    participationStatusButton(for: mine)
                }
            }
        } else if pendingOpening != nil {
            closedRegistrationLabel
        } else if feed.participationState(for: occurrence) == .requested {
            requestPendingRow
        } else if feed.participationState(for: occurrence) == .requestDeclined {
            Label("لم يُقبل طلبك", systemImage: "xmark.circle.fill")
                .font(TamrinFont.font(size: 16, weight: .bold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity)
                .frame(height: TamrinControlMetrics.glassActionHeight)
                .background(.white.opacity(0.08), in: .capsule)
        } else {
            let full = occurrence.capacity > 0 && confirmedCount >= occurrence.capacity
            // A full session that closes at capacity has nothing to tap: the
            // label used to promise a waiting list that the server would then
            // refuse to seat anyone on.
            let closed = full && occurrence.capacityPolicy == .closed
            VStack(spacing: 10) {
                if closed {
                    // Nothing to press: every seat is taken and the organizer
                    // did not open a reserve list.
                    Label("التسجيل مغلق", systemImage: "lock.fill")
                        .font(TamrinFont.font(size: 16, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                        .frame(height: TamrinControlMetrics.glassActionHeight)
                        .background(.white.opacity(0.08), in: .capsule)
                        .accessibilityLabel("التسجيل مغلق، اكتمل العدد")
                        .accessibilityHint("اكتمل العدد وهذا الموعد يقفل التسجيل عند الاكتمال")
                } else {
                    Button {
                        Haptics.impact(.medium)
                        showRegisterFlow = true
                    } label: {
                        // A request says nothing about how full the list is.
                        let reserve = full && occurrence.registrationSettings.approvalMode == .auto
                        Label(
                            reserve ? String(localized: "سجل كاحتياط") : String(localized: "سجل في التمرين"),
                            systemImage: reserve ? "person.badge.clock.fill" : "plus"
                        )
                        .font(TamrinFont.font(size: 16, weight: .bold))
                        .foregroundStyle(TamrinTheme.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: TamrinControlMetrics.glassActionHeight)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .tint(.white.opacity(0.94))
                }
            }
        }
    }

    /// Adds one companion to a free exercise. Returns nil on success, or the
    /// reason it did not happen, which the sheet shows in place.
    @MainActor
    private func addCompanion(named name: String) async -> String? {
        do {
            // A paid guest owes against the guest destination, the same one
            // the registration flow reads for guests.
            let destination = try await (occurrence.price > 0
                ? feed.guestPaymentDestination(for: occurrence)
                : feed.paymentDestination(for: occurrence))
            let outcome = await feed.addGuests(
                [name],
                to: occurrence,
                expectedDestination: destination
            )
            if case .failure(let message) = outcome { return message }
            await feed.reloadRoster(occurrence.id)
            return nil
        } catch {
            return String(localized: "تعذر إضافة اللاعب. تحقق من اتصالك وحاول مرة أخرى.")
        }
    }

    /// A statement of where the money stands. Not a button: neither state has
    /// anything for the player to do — one is waiting on the organizer, the
    /// other is finished.
    private func paymentStateRow(
        title: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(TamrinFont.font(size: 15, weight: .bold))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .frame(height: TamrinControlMetrics.glassActionHeight)
        .background(.white.opacity(0.08), in: .capsule)
        .accessibilityElement(children: .combine)
    }

    private func participationStatusButton(for member: FeedMember) -> some View {
        Button { showWithdrawConfirm = true } label: {
            HStack(spacing: 10) {
                Image(systemName: member.status == .waitlisted ? "clock.fill" : "checkmark.circle.fill")
                    .foregroundStyle(member.status == .waitlisted ? .orange : TamrinTheme.success)
                Text(member.status == .waitlisted ? String(localized: "أنت في قائمة الانتظار") : String(localized: "مكانك محفوظ"))
                    .font(TamrinFont.font(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text(member.status == .waitlisted ? String(localized: "انسحب") : String(localized: "اعتذر"))
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .foregroundStyle(.red.opacity(0.95))
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: TamrinControlMetrics.glassActionHeight)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
        .accessibilityHint("يفتح تأكيد الاعتذار عن الموعد")
    }

    /// Clamped so an over-subscribed list cannot draw past the track.
    private var filledFraction: CGFloat {
        guard occurrence.capacity > 0 else { return 0 }
        return min(CGFloat(confirmedCount) / CGFloat(occurrence.capacity), 1)
    }

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("المسجلون في الموعد")
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                // "٩ من ١٤" — the word «من» disambiguates registered-vs-capacity
                // and pins the bidi order (the designer's "9\14" could flip in RTL).
                Text("\(confirmedCount.formatted(.number.locale(.tamrin))) من \(occurrence.capacity.formatted(.number.locale(.tamrin)))")
                    .font(TamrinFont.font(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
            }
            // Drawn rather than tinted: a `ProgressView` owns its 4pt height,
            // and scaling it up stretches the caps with it. `.leading` is the
            // right edge here, so the fill grows the way the page reads.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.24))
                    Capsule()
                        .fill(.white)
                        .frame(width: proxy.size.width * filledFraction)
                }
            }
            .frame(height: 7)
            .animation(.smooth(duration: 0.3), value: filledFraction)
            .accessibilityElement()
            .accessibilityLabel("المسجلون")
            .accessibilityValue("\(confirmedCount.formatted(.number.locale(.tamrin))) من \(occurrence.capacity.formatted(.number.locale(.tamrin)))")
            if waitingCount > 0 {
                Text("\(waitingCount.formatted(.number.locale(.tamrin))) في قائمة الانتظار")
                    .font(TamrinFont.font(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
            } else if occurrence.capacityPolicy == .closed {
                Text("يقفل التسجيل عند اكتمال العدد")
                    .font(TamrinFont.font(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(16)
        .tamrinGlassCard()
    }

    /// The list itself moved to its own page, so the detail screen keeps one
    /// row per section: name, how many, and a chevron that says it opens.
    private var declinedResponsesButton: some View {
        Button {
            showDeclinedResponses = true
        } label: {
            EventActionTile(symbol: "person.crop.circle.badge.xmark", title: String(localized: "المعتذرون")) {
                Text(declinedResponses.count.formatted(.number.locale(.tamrin)))
                    .font(TamrinFont.font(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.white.opacity(0.22), in: .capsule)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("المعتذرون، \(declinedResponses.count.formatted(.number.locale(.tamrin)))")
        .accessibilityHint("يفتح قائمة المعتذرين وأسبابهم")
    }

    // MARK: - Lineup

    /// Splitting the sides is the organizer's job, and only while the exercise
    /// is still going ahead.
    private var canBuildLineup: Bool {
        feed.isCurrentTeamOwner && !occurrence.isCancelled && !isHistorical
    }

    /// Splitting the sides is the organizer's job; reading the result is
    /// everyone's. Gating the whole section on ownership meant a player could
    /// not see which side he was on — which is the one thing he opens this page
    /// for once a split exists.
    private var showsLineup: Bool {
        !occurrence.isCancelled && (canBuildLineup || resolvedLineup != nil)
    }

    /// The saved split against today's roster. Names, positions and photos are
    /// read fresh, so a player who left the exercise simply is not drawn.
    private var resolvedLineup: LineupTeams? {
        guard let lineupPlan else { return nil }
        let teams = lineupPlan.resolve(
            against: feed.lineupCandidates(
                for: occurrence,
                usesFootballPositions: lineupSportStyle.usesFootballFeatures
            )
        ).teams
        return teams.allPlayers.isEmpty ? nil : teams
    }

    private var displayedLineup: LineupTeams? {
        if lineupCardPresentation != nil, let lineupTransitionTeams {
            return lineupTransitionTeams
        }
        return resolvedLineup
    }

    /// The side the signed-in person plays on, when he is in the split at all.
    ///
    /// Matched through the roster rather than against `currentUserID` directly:
    /// a lineup player carries the registration row's id, not the account's,
    /// and the two are only the same by coincidence in some rows.
    private func mySide(in teams: LineupTeams) -> LineupSide? {
        guard let mine = roster.first(where: { $0.userId == feed.currentUserID }) else { return nil }
        return LineupSide.allCases.first { side in
            teams[side].contains { $0.id == mine.id }
        }
    }

    @ViewBuilder
    private func lineupSection(sideBySide: Bool) -> some View {
        HStack(spacing: 8) {
            Text("التشكيلة")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            // Who can see it, told to the organizer alone: he is the only one
            // who ever sees a draft, and the only one who wonders whether his
            // players have it.
            if displayedLineup != nil, feed.isOwner(of: occurrence) {
                // One look for both states: only the word and the eye change.
                let isPublished = LineupStore.isPublished(eventID: occurrence.id)
                Label(
                    isPublished ? String(localized: "منشورة") : String(localized: "مسودة، ما يشوفها غيرك"),
                    systemImage: isPublished ? "eye" : "eye.slash"
                )
                .font(TamrinFont.font(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.white.opacity(0.12), in: .capsule)
                .contentTransition(.opacity)
                .animation(.smooth(duration: 0.3), value: isPublished)
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 4)

        if let teams = displayedLineup {
            // Each side is one card you press to go in — one showing its pitch,
            // the other resting under it. The level each side adds up to is the
            // organizer's working number while he splits; here the cards are
            // only the answer.
            //
            // The open one is the side this person is on. He came to see where
            // he is playing, and having to open the other card to find himself
            // is a step that exists for no one. The first side stays the
            // default for anyone not in the split — an organizer who is not
            // playing, or someone reading before he registers.
            let openSide = mySide(in: teams) ?? .first
            // Side by side there is room for both pitches, so neither rests
            // folded under the other.
            let layout = sideBySide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                : AnyLayout(VStackLayout(spacing: 14))
            layout {
                ForEach(LineupSide.allCases) { side in
                    let card = LineupTeamCard(
                        side: side,
                        players: teams[side],
                        isExpanded: sideBySide || side == openSide,
                        sportStyle: lineupSportStyle,
                        onOpen: { openLineup(from: .card(side)) },
                        showsLevel: false,
                        thoughts: feed.lineupThoughtsBySeat(for: occurrence)
                    )
                    .clipShape(TamrinCard.shape)

                    let isPresentedCard = lineupCardPresentation == side
                    card
                        .matchedGeometryEffect(
                            id: LineupZoomSource.card(side),
                            in: lineupZoom,
                            properties: .frame,
                            anchor: .center,
                            // Hand ownership to the always-visible overlay hero on
                            // open, then back to this hidden anchor on close.
                            isSource: !isPresentedCard || !lineupCardExpanded
                        )
                        // Keep the source's geometry alive without crossfading a
                        // second card over the hero while either flight is moving.
                        .opacity(isPresentedCard ? 0 : 1)
                        // Wallet's stacked card is four points narrower per side
                        // than the detail card, giving the flight a 1.023× breath.
                        .padding(.horizontal, sideBySide ? 0 : 4)
                        .frame(maxWidth: .infinity)
                }
            }
        } else if canBuildLineup {
            buildLineupButton
        }
    }

    private func finishLineup(with plan: LineupPlan?) {
        lineupPlan = plan
    }

    /// Opens the page out of the card that was pressed.
    private func openLineup(from source: LineupZoomSource) {
        Haptics.impact(.light)
        lineupTransitionTask?.cancel()

        switch source {
        case .entry:
            lineupTransitionTeams = nil
            lineupCoverPresentation = source

        case .card(let side):
            lineupTransitionTeams = resolvedLineup
            lineupCardExpanded = false
            lineupBackdropVisible = false
            lineupDetailsVisible = false
            lineupCardSettled = false
            lineupCardIsClosing = false
            // Install an invisible destination first. Its measured geometry
            // starts the hand-off once SwiftUI has actually laid it out.
            lineupCardPresentation = side
        }
    }

    /// `onGeometryChange` in the destination calls this only after its card
    /// has a real frame. That makes the first matched frame deterministic even
    /// when a device misses a display refresh under load.
    private func startLineupCardTransition(for side: LineupSide) {
        guard lineupCardPresentation == side,
              !lineupCardExpanded,
              !lineupCardIsClosing else { return }

        lineupTransitionTask?.cancel()

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) {
                lineupCardExpanded = true
                lineupBackdropVisible = true
                lineupDetailsVisible = true
            }
            lineupTransitionTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(190))
                guard !Task.isCancelled,
                      lineupCardPresentation == side,
                      !lineupCardIsClosing else { return }
                lineupCardSettled = true
            }
            return
        }

        // A fixed timing curve keeps the card's travel direct and predictable:
        // no overshoot, damping, or second settling beat at either endpoint.
        withAnimation(.easeInOut(duration: 0.32)) {
            lineupCardExpanded = true
        }
        // The old page falls away on its own curve. An ease-in starts almost
        // clear, keeping the selected card sharp at hand-off, then reaches a
        // full fade over the destination's already-soft art at about 220 ms.
        withAnimation(.easeIn(duration: 0.22)) {
            lineupBackdropVisible = true
        }

        lineupTransitionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled,
                  lineupCardPresentation == side,
                  !lineupCardIsClosing else { return }
            withAnimation(.easeOut(duration: 0.20)) {
                lineupDetailsVisible = true
            }

            // The header can be visible during the last part of the flight, but
            // it must not swap teams underneath the moving hero.
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled,
                  lineupCardPresentation == side,
                  !lineupCardIsClosing else { return }
            lineupCardSettled = true
        }
    }

    /// The list begins softening on the same frame as the card returns.
    private func closeLineupCard() {
        guard let side = lineupCardPresentation, !lineupCardIsClosing else { return }
        lineupTransitionTask?.cancel()
        lineupCardIsClosing = true
        lineupCardSettled = false

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.18)) {
                lineupDetailsVisible = false
                lineupCardExpanded = false
                lineupBackdropVisible = false
            }
        } else {
            withAnimation(.easeIn(duration: 0.14)) {
                lineupDetailsVisible = false
            }
            withAnimation(.easeInOut(duration: 0.28)) {
                lineupCardExpanded = false
            }
            withAnimation(.easeOut(duration: 0.20)) {
                lineupBackdropVisible = false
            }
        }

        // Keep the transparent page alive until the returning card has reached
        // the source exactly; removing it earlier exposes the folded anchor.
        lineupTransitionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 190 : 300))
            guard !Task.isCancelled,
                  lineupCardPresentation == side,
                  !lineupCardExpanded else { return }
            lineupCardPresentation = nil
            lineupTransitionTeams = nil
            lineupCardIsClosing = false
        }
    }

    private var buildLineupButton: some View {
        Button {
            openLineup(from: .entry)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "shuffle")
                    .font(.system(size: 15, weight: .semibold))
                Text("قسّم الفريقين")
                    .font(TamrinFont.font(size: 15, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 14)
            .tamrinGlassCard()
            .contentShape(.rect)
        }
        .buttonStyle(SpringCardPressStyle())
        .matchedTransitionSource(id: LineupZoomSource.entry, in: lineupZoom)
        .accessibilityLabel("قسّم الفريقين")
        .accessibilityHint("يفتح صفحة التشكيلة لتقسيم المسجلين على فريقين")
    }

    private func declineReasonDisplay(for response: EventMemberResponseRecord) -> String {
        let customReason = response.reasonText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let customReason, !customReason.isEmpty { return customReason }

        switch response.reasonCode {
        case "traveling": return String(localized: "مسافر")
        case "tired": return String(localized: "تعبان")
        case "injured": return String(localized: "مصاب")
        case "commitment": return String(localized: "لدي ارتباط")
        case "other": return String(localized: "أخرى")
        default: return String(localized: "لم يُذكر سبب")
        }
    }

    @ViewBuilder
    private var rosterRows: some View {
        if seatedRoster.isEmpty {
            Text("كن أول المسجلين.")
                .font(TamrinFont.subheadline)
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .tamrinGlassCard()
        } else {
            // Tighter than the 14 the page uses between its sections, so the
            // roster reads as one block of names rather than separate cards —
            // while the manual-registration row above keeps that wider gap and
            // stays visibly apart from the people.
            LazyVStack(spacing: 8) {
                ForEach(seatedRoster) { person in
                    rosterRow(for: person)
                }
            }
            .animation(paymentReviewAnimation, value: seatedRoster.map(\.status))
        }
    }

    /// The queue gets its own heading rather than orange marks inside the
    /// seated list: these people are not registered, and the order matters --
    /// it is exactly the order the server promotes in when a seat frees.
    @ViewBuilder
    private var waitlistSection: some View {
        if !waitingRoster.isEmpty {
            Text("قائمة الانتظار")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 8)
                .padding(.horizontal, 4)

            Text("أول ما يعتذر أحد، ينحجز المكان لأول واحد بالقائمة تلقائيًا.")
                .font(TamrinFont.font(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .padding(.horizontal, 4)

            LazyVStack(spacing: 8) {
                ForEach(Array(waitingRoster.enumerated()), id: \.element.id) { index, person in
                    MemberRowCard(
                        name: person.name,
                        subtitle: waitlistSubtitle(for: person, at: index),
                        avatarImageData: avatarData(for: person),
                        avatarImageUrl: person.avatarUrl
                    ) {
                        Text("\((index + 1).formatted(.number.locale(.tamrin)))")
                            .font(TamrinFont.font(size: 13, weight: .bold))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                            .accessibilityLabel("الدور \((index + 1).formatted(.number.locale(.tamrin)))")
                    }
                    .contentShape(.rect)
                    .onTapGesture { memberInDetails = person }
                }
            }
        }
    }

    /// The colour money wears in this app, on both ends of the transfer.
    static let moneyGreen = Color(red: 0.15, green: 0.56, blue: 0.38)

    private var paymentReviewAnimation: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.42, extraBounce: 0)
    }

    /// Reactions on a registration were taken out (Faris, 16 Dec 2026): the
    /// row is the card alone again.
    private func rosterRow(for person: FeedMember) -> some View {
        rosterCard(for: person)
    }

    private func rosterCard(for person: FeedMember) -> some View {
        let isReviewing = showsPaymentReview(for: person)
        return VStack(spacing: 0) {
            MemberRowCard(
                name: person.name,
                subtitle: rosterSubtitle(for: person),
                avatarImageData: avatarData(for: person),
                avatarImageUrl: person.avatarUrl,
                // Keep the same outer surface as the payment panel folds away.
                drawsCard: false
            ) {
                HStack(spacing: 6) {
                    rosterStatusAccessory(for: person)
                    if feed.isCurrentTeamOwner {
                        rosterMenu(for: person)
                    }
                }
            }

            .contentShape(.rect)
            .onTapGesture { memberInDetails = person }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("يفتح تفاصيل اللاعب وتقييمه")
            .accessibilityAction { memberInDetails = person }

            // A declared transfer is a question put to the organizer, so the
            // card grows to ask it in words rather than leaving two glyphs to
            // carry the decision.
            if isReviewing {
                paymentReviewPanel(for: person)
                    .transition(.opacity)
            }
        }
        // A stable view hierarchy lets the surface and surrounding rows resize
        // together; swapping the background branch used to replace the card.
        .clipped()
        .tamrinGlassCard()
        .animation(paymentReviewAnimation, value: isReviewing)
    }

    /// Only the states that need acting on carry a mark. A confirmed seat is
    /// the norm on this list, so it shows nothing — being in the list is
    /// already what says it.
    @ViewBuilder
    private func rosterStatusAccessory(for person: FeedMember) -> some View {
        if person.status == .waitlisted {
            Image(systemName: "clock")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
        } else if person.status == .paymentPending, !feed.isCurrentTeamOwner {
            Image(systemName: "hourglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityLabel("بانتظار تأكيد وصول القطة")
        }
    }

    /// One follow-up payment may contain several guest rows. Show a single
    /// confirm/reject control for their shared registrar instead of repeating
    /// the same payment decision on every name.
    private func isPrimaryPendingPaymentRow(_ member: FeedMember) -> Bool {
        guard let ownerID = member.paymentOwnerId else { return false }
        let pendingRows = roster.filter {
            $0.status == .paymentPending && $0.paymentOwnerId == ownerID
        }
        let primaryRow = pendingRows.first { $0.userId == ownerID }
            ?? pendingRows.first
        return primaryRow?.id == member.id
    }

    /// Manual registration is a real seat, so it follows the same rules as a
    /// member's own: the exercise must be live and its list still open.
    private var canRegisterManually: Bool {
        feed.isCurrentTeamOwner
            && occurrence.isPublished
            && !occurrence.isCancelled
            && !isHistorical
    }

    private func showReminderToast(_ message: String) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            reminderToast = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            guard reminderToast == message else { return }
            withAnimation(.easeOut(duration: 0.2)) { reminderToast = nil }
        }
    }

    /// Directions need somewhere to go: a pin, or failing that a place name a
    /// maps app can search for.
    private var hasDirections: Bool {
        (occurrence.latitude != nil && occurrence.longitude != nil) || !venueName.isEmpty
    }

    // MARK: - Share

    /// What this tile hands out is the way into the exercise, not the date in
    /// front of it. That belongs to the exercise, so publishing the date has no
    /// say in it and the tile is there every time an organizer opens the page.
    private var teamInvite: FeedTeam? {
        guard feed.isCurrentTeamOwner, let team = feed.currentTeam else { return nil }
        return team.inviteURL == nil && team.inviteCode.isEmpty ? nil : team
    }

    /// Inviting into the exercise is an organizer's act: members open dates,
    /// they don't hand out the door to the exercise itself.
    private var canShareJoinLink: Bool {
        teamInvite != nil
    }

    @ViewBuilder
    private var shareButton: some View {
        if let team = teamInvite {
            ShareLink(
                item: teamInviteItem(team),
                subject: Text("انضم إلى \(team.name)"),
                message: Text(teamInviteMessage(team))
            ) {
                EventActionTile(symbol: "square.and.arrow.up.fill", title: String(localized: "مشاركة"))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("مشاركة رابط الانضمام للتمرين")
        }
    }

    /// Share stays available before the backend has issued a join URL — the
    /// invite code alone is enough to join.
    private func teamInviteItem(_ team: FeedTeam) -> String {
        team.inviteURL?.absoluteString ?? team.inviteCode
    }

    private func teamInviteMessage(_ team: FeedTeam) -> String {
        team.inviteURL == nil
            ? String(localized: "انضم لتمريننا برمز الدعوة: \(team.inviteCode)")
            : String(localized: "هذا رابط الانضمام لتمريننا")
    }

    /// A plain menu, not a popover: the choice is two labelled destinations,
    /// which is exactly what the platform's own dropdown is for.
    private var directionsButton: some View {
        Menu {
            // Each row carries the app's own mark rather than a generic
            // symbol — a menu of destinations reads as the apps themselves.
            // The catalogue images are template-rendered, so the menu tints
            // them like any system glyph.
            Button {
                openDirections(.hudhud)
            } label: {
                Label { Text("هدهد") } icon: { Image("MapAppHudhud") }
            }

            Button {
                openDirections(.googleMaps)
            } label: {
                Label { Text("خرائط قوقل") } icon: { Image("MapAppGoogleMaps") }
            }
        } label: {
            EventActionRow(symbol: "arrow.triangle.turn.up.right.diamond.fill", title: directionsTitle)
        }
        .accessibilityLabel(venueName.isEmpty ? String(localized: "الاتجاهات") : String(localized: "الاتجاهات إلى \(venueName)"))
        .accessibilityHint("يفتح قائمة تطبيقات الخرائط")
    }

    private var venueName: String {
        occurrence.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The venue names itself when it can; otherwise the action does.
    private var directionsTitle: String {
        venueName.isEmpty ? String(localized: "الاتجاهات") : venueName
    }

    private func openDirections(_ provider: EventDirectionsProvider) {
        Haptics.impact(.light)
        Task {
            let destination = EventDirectionsDestination(
                latitude: occurrence.latitude,
                longitude: occurrence.longitude,
                name: occurrence.locationName,
                mapLink: provider == .hudhud ? await feed.loadMapLink(for: occurrence.id) : nil
            )
            guard let url = provider.url(for: destination) else { return }
            await UIApplication.shared.open(url)
        }
    }

    /// A reminder is only meaningful once the exercise is out and still live.
    private var canRemindMembers: Bool {
        feed.isCurrentTeamOwner
            && occurrence.isPublished
            && !occurrence.isCancelled
            && !isHistorical
    }

    /// After the whistle only the money is left to remind anyone of, so the
    /// tile sends that one thing and carries its name. It goes when the share
    /// lapses: a request after that opens a page with nothing to pay on it.
    private var canRequestPayment: Bool {
        feed.isCurrentTeamOwner
            && occurrence.isPublished
            && !occurrence.isCancelled
            && isHistorical
            && occurrence.price > 0
            && scheduleClock < occurrence.shareLapsesAt
    }

    private var remindMembersButton: some View {
        Button {
            showMemberReminder = true
        } label: {
            EventActionTile(symbol: "bell.badge.fill", title: String(localized: "الإشعارات"))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("إشعار الأعضاء")
        .accessibilityHint("يفتح خيارات تذكير الأعضاء بالتسجيل أو بدفع القطة")
    }

    // MARK: - Registration settings

    /// When registration opens, while that is still ahead. Nil once it is
    /// open, and on anything that has finished or been skipped.
    private var pendingOpening: Date? {
        guard let opensAt = occurrence.registrationOpensAt,
              opensAt > scheduleClock,
              !occurrence.isCancelled,
              !isHistorical else { return nil }
        return opensAt
    }

    private var openNowAction: (() -> Void)? {
        guard feed.isOwner(of: occurrence) else { return nil }
        return { openRegistrationNow() }
    }

    private var actionTileCount: Int {
        [!declinedResponses.isEmpty, canRemindMembers, canRequestPayment, canShareJoinLink, canEditSettings]
            .filter { $0 }.count
    }

    private var canEditSettings: Bool {
        feed.isOwner(of: occurrence) && !occurrence.isCancelled && !isHistorical
    }

    private var settingsButton: some View {
        Button {
            showExerciseSettings = true
        } label: {
            EventActionTile(symbol: "gearshape.fill", title: String(localized: "الإعدادات"))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("الإعدادات")
    }

    /// The register button itself, at half strength: the same place and
    /// shape the member will press once it opens, just not yet.
    private var closedRegistrationLabel: some View {
        Button {} label: {
            Label("التسجيل مغلق", systemImage: "lock.fill")
                .font(TamrinFont.font(size: 16, weight: .bold))
                .foregroundStyle(TamrinTheme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: TamrinControlMetrics.glassActionHeight)
                .contentShape(.capsule)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
        .tint(.white.opacity(0.94))
        .allowsHitTesting(false)
        .opacity(0.5)
        .accessibilityAddTraits(.isStaticText)
    }

    /// Asked, not seated. Nothing here hints at how the request stands
    /// against anyone else's.
    private var requestPendingRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass")
                .foregroundStyle(.orange)
            Text("طلبك عند المشرف")
                .font(TamrinFont.font(size: 15, weight: .bold))
                .foregroundStyle(.white)
            Spacer()
            if withdrawingRequest {
                ProgressView().tint(.white)
            } else {
                Button("اسحب الطلب") { withdrawRequest() }
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .foregroundStyle(.red.opacity(0.95))
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .frame(height: TamrinControlMetrics.glassActionHeight)
        .background(.white.opacity(0.08), in: .capsule)
    }

    private var registrationRequests: [FeedRegistrationRequest] {
        guard feed.isOwner(of: occurrence),
              occurrence.registrationSettings.approvalMode == .manual,
              !isHistorical else { return [] }
        return feed.registrationRequests(for: occurrence)
    }

    @ViewBuilder
    private var registrationRequestsSection: some View {
        let requests = registrationRequests
        if !requests.isEmpty {
            HStack(spacing: 8) {
                Text("طلبات التسجيل")
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                Text(requests.count.formatted(.number.locale(.tamrin)))
                    .font(TamrinFont.font(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.white.opacity(0.22), in: .capsule)
            }
            .padding(.top, 8)
            .padding(.horizontal, 4)

            LazyVStack(spacing: 8) {
                ForEach(requests) { request in
                    requestCard(request)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.smooth(duration: 0.3), value: requests.map(\.id))
        }
    }

    /// One card per person. A guest stands as their own request, and the
    /// line under their name says which member asked to bring them.
    private func requestCard(_ request: FeedRegistrationRequest) -> some View {
        MemberRowCard(
            name: request.name,
            subtitle: request.isGuest ? String(localized: "سجّله \(request.requesterName)") : nil,
            avatarImageUrl: request.avatarUrl
        ) {
            requestActions(for: request)
        }
    }

    @ViewBuilder
    private func requestActions(for request: FeedRegistrationRequest) -> some View {
        if requestInFlight == request.id {
            ProgressView()
                .tint(.white)
                .frame(width: TamrinControlMetrics.touchTarget, height: TamrinControlMetrics.touchTarget)
        } else {
            HStack(spacing: 8) {
                Button {
                    respond(to: request, accept: false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.red)
                        .frame(width: 36, height: 36)
                        .background(.red.opacity(0.1), in: .circle)
                }
                .accessibilityLabel("رفض طلب \(request.name)")

                Button {
                    respond(to: request, accept: true)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(TamrinTheme.success)
                        .frame(width: 36, height: 36)
                        .background(TamrinTheme.success.opacity(0.1), in: .circle)
                }
                .accessibilityLabel("قبول طلب \(request.name)")
            }
            .buttonStyle(.plain)
            .disabled(requestInFlight != nil)
        }
    }

    private func respond(to request: FeedRegistrationRequest, accept: Bool) {
        guard requestInFlight == nil else { return }
        requestInFlight = request.id
        Task {
            let message = await feed.respond(to: request, accept: accept, on: occurrence)
            requestInFlight = nil
            if let message {
                Haptics.error()
                actionErrorMessage = message
            } else {
                accept ? Haptics.success() : Haptics.impact(.light)
            }
        }
    }

    private func openRegistrationNow() {
        guard !isOpeningRegistration else { return }
        isOpeningRegistration = true
        Task {
            let message = await feed.openRegistrationNow(for: occurrence)
            isOpeningRegistration = false
            if let message {
                Haptics.error()
                actionErrorMessage = message
            } else {
                Haptics.success()
                scheduleClock = .now
            }
        }
    }

    private func withdrawRequest() {
        guard !withdrawingRequest else { return }
        withdrawingRequest = true
        Task {
            let message = await feed.withdrawRequest(from: occurrence)
            withdrawingRequest = false
            if let message {
                Haptics.error()
                actionErrorMessage = message
            }
        }
    }

    private var manualAddButton: some View {
        Button {
            showManualAdd = true
        } label: {
            // Centred label with a bare plus beside it: this row is an action,
            // not a person, so it deliberately drops the avatar column the
            // member cards above it line up on.
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                Text("تسجيل لاعب يدويًا")
                    .font(TamrinFont.font(size: 15, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 14)
            .tamrinGlassCard()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("تسجيل لاعب يدويًا")
    }

    @ViewBuilder
    private func rosterMenu(for member: FeedMember) -> some View {
        if removalInFlight == member.id {
            ProgressView()
                .tint(.white)
                .frame(width: TamrinControlMetrics.touchTarget, height: TamrinControlMetrics.touchTarget)
        } else {
            Menu {
                Button("تفاصيل اللاعب", systemImage: "info.circle") {
                    memberInDetails = member
                }
                // Cash in hand or a transfer nobody declared: the organizer
                // settles it themselves. Past workouts too — that is often
                // when the money changes hands.
                if member.status == .awaitingPayment, member.paymentOwnerId != nil {
                    Button("وصلتني القطة", systemImage: "checkmark.circle") {
                        confirmPayment(member)
                    }
                }
                if !isHistorical {
                    Button("إزالة اللاعب من التمرين", systemImage: "person.badge.minus", role: .destructive) {
                        memberAwaitingRemoval = member
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(
                        width: TamrinControlMetrics.touchTarget,
                        height: TamrinControlMetrics.touchTarget
                    )
                    .contentShape(.rect)
            }
            .accessibilityLabel("خيارات \(member.name)")
        }
    }

    private func removeParticipant(_ member: FeedMember) {
        guard removalInFlight == nil else { return }
        removalInFlight = member.id
        Task {
            // The organizer removes anyone through their own RPC. A member
            // removing their own guest goes through remove_my_guest, which is
            // the path that also returns that seat's share.
            let outcome = feed.isCurrentTeamOwner
                ? await feed.removeParticipant(member, from: occurrence)
                : await feed.removeMyGuest(member, from: occurrence)
            removalInFlight = nil
            switch outcome {
            case .success:
                Haptics.success()
            case .failure(let message):
                actionErrorMessage = message
                Haptics.error()
            case .seatsFullOfferWaitlist, .closedAtCapacity, .paymentOwed, .requested:
                actionErrorMessage = String(localized: "اكتملت المقاعد لهذا الموعد.")
                Haptics.error()
            }
        }
    }

    /// Only the organizer decides, once per payer — a follow-up request can
    /// carry several guest rows that share one transfer.
    private func showsPaymentReview(for member: FeedMember) -> Bool {
        !occurrence.isCancelled
            && feed.isCurrentTeamOwner
            && member.status == .paymentPending
            && isPrimaryPendingPaymentRow(member)
    }

    /// The question and its two answers, filling the card's width.
    private func paymentReviewPanel(for member: FeedMember) -> some View {
        VStack(spacing: 10) {
            Text("هل وصلتك قطة «\(member.name.firstNameOnly)»؟")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if paymentActionInFlight == member.paymentOwnerId {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, minHeight: TamrinControlMetrics.touchTarget)
            } else {
                HStack(spacing: 10) {
                    paymentAnswerButton(
                        title: String(localized: "وصلت"),
                        isAffirmative: true
                    ) { confirmPayment(member) }
                    .accessibilityLabel("تأكيد وصول قطة \(member.name)")

                    paymentAnswerButton(
                        title: String(localized: "باقي"),
                        isAffirmative: false
                    ) { memberAwaitingRejection = member }
                    .accessibilityLabel("قطة \(member.name) لم تصل بعد")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    /// Flat translucent fills keep the payment actions quiet on the roster.
    private func paymentAnswerButton(
        title: String,
        isAffirmative: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(TamrinFont.font(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: TamrinControlMetrics.touchTarget)
                .background(
                    isAffirmative ? Self.moneyGreen.opacity(0.5) : Color.white.opacity(0.1),
                    in: .capsule
                )
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func paymentReviewActions(for member: FeedMember) -> some View {
        HStack(spacing: 6) {
            if paymentActionInFlight == member.paymentOwnerId {
                ProgressView()
                    .tint(.white)
                    .frame(width: TamrinControlMetrics.touchTarget, height: TamrinControlMetrics.touchTarget)
            } else {
                Button {
                    confirmPayment(member)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(TamrinTheme.success)
                        .frame(width: 36, height: 36)
                        .background(TamrinTheme.success.opacity(0.1), in: .circle)
                        .frame(minWidth: TamrinControlMetrics.touchTarget, minHeight: TamrinControlMetrics.touchTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("تأكيد دفعة \(member.name)")

                Button {
                    memberAwaitingRejection = member
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.red)
                        .frame(width: 36, height: 36)
                        .background(.red.opacity(0.14), in: .circle)
                        .frame(minWidth: TamrinControlMetrics.touchTarget, minHeight: TamrinControlMetrics.touchTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("رفض دفعة \(member.name)")
            }
        }
    }

    private func confirmPayment(_ member: FeedMember) {
        guard let joinerId = member.paymentOwnerId, paymentActionInFlight == nil else { return }
        paymentActionInFlight = joinerId
        Task {
            let outcome = await feed.confirmPayment(for: member, in: occurrence)
            paymentActionInFlight = nil
            switch outcome {
            case .success:
                Haptics.success()
            case .failure(let message):
                actionErrorMessage = message
                Haptics.error()
            case .seatsFullOfferWaitlist, .closedAtCapacity, .paymentOwed, .requested:
                actionErrorMessage = String(localized: "اكتملت المقاعد لهذا الموعد.")
                Haptics.error()
            }
        }
    }

    private func rejectPayment(_ member: FeedMember) {
        guard let joinerId = member.paymentOwnerId, paymentActionInFlight == nil else { return }
        paymentActionInFlight = joinerId
        Task {
            let outcome = await feed.rejectPayment(for: member, in: occurrence)
            paymentActionInFlight = nil
            switch outcome {
            case .success:
                Haptics.success()
            case .failure(let message):
                actionErrorMessage = message
                Haptics.error()
            case .seatsFullOfferWaitlist, .closedAtCapacity, .paymentOwed, .requested:
                actionErrorMessage = String(localized: "اكتملت المقاعد لهذا الموعد.")
                Haptics.error()
            }
        }
    }
}

/// One presentation change per finger gesture. A return scroll that starts
/// below the top (or an inertial bounce) cannot accidentally fold the page.
private final class ScheduleScrollSession {
    private var beganExpanded = false
    private var beganAtTop = false
    private var consumed = true
    var isDragging = false

    func begin(expanded: Bool, offset: CGFloat) {
        beganExpanded = expanded
        beganAtTop = offset <= 1
        consumed = false
        isDragging = false
    }

    func consumeCollapse(offset: CGFloat) -> Bool {
        guard isDragging, !consumed, beganExpanded, beganAtTop, offset < -18 else { return false }
        consumed = true
        return true
    }
}

/// Admit only vertical pans before the compact ScrollView can move. Horizontal
/// movement stays with the date pager. Scroll wheels and trackpads follow the
/// same rule as touch, without relying on SwiftUI scroll-phase notifications.
private struct ScheduleCardOpeningGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let open: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .all
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.state == .began { open() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }
    }
}

/// Blur once off the main actor, then slide a bitmap and its lightweight mask.
/// The sharp photograph remains visible while a new frost image is prepared.
private struct EventDetailFrostArtwork: View {
    let artName: String
    let size: CGSize
    @State private var rendered: UIImage?

    init(artName: String, size: CGSize) {
        self.artName = artName
        self.size = size
        _rendered = State(initialValue: SportArtLibrary.cachedDetailFrostImage(named: artName, size: size))
    }

    var body: some View {
        GeometryReader { geometry in
            if let rendered {
                Image(uiImage: rendered).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .task(id: "\(artName):\(Int(size.width))x\(Int(size.height))") {
            let name = artName
            let viewport = size
            let worker = Task.detached(priority: .userInitiated) {
                SportArtLibrary.detailFrostImage(named: name, size: viewport)
            }
            let image = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            rendered = image
        }
    }
}

/// Who apologised and why, on its own page: a full-screen cover that rises from
/// the bottom over the blurred, dimmed exercise artwork. The bar is a centred
/// title with a single light circular Done button on the far side, and each
/// person is one wide, softly rounded card — name over reason, avatar leading.
private struct DeclinedResponsesPage: View {
    let responses: [EventMemberResponseRecord]
    let reasonDisplay: (EventMemberResponseRecord) -> String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.hasVerticalBar) private var hasVerticalBar

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader

                VStack(spacing: 8) {
                    ForEach(responses) { response in
                        row(for: response)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .safeAreaInset(edge: .top) { topBar }
        // iPhone Duo's cover screen: the close button would sit under the
        // camera, so the system places it in its vertical bar instead.
        .toolbar {
            if hasVerticalBar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
            }
        }
        // The page sits in the vertical bar's navigation stack, which paints
        // its own background. Clearing it keeps the cover's blurred, dimmed
        // presentation background visible on every iPhone.
        .containerBackground(.clear, for: .navigation)
        .environment(\.layoutDirection, .tamrin)
        .colorScheme(.dark)
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Label("إغلاق", systemImage: "xmark")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .frame(
                    width: TamrinControlMetrics.glassIconContent,
                    height: TamrinControlMetrics.glassIconContent
                )
        }
        .accessibilityLabel("إغلاق")
    }

    private var topBar: some View {
        ZStack {
            Text("المعتذرون")
                .font(TamrinFont.font(size: 17, weight: .bold))
                .foregroundStyle(.white)

            if !hasVerticalBar {
                HStack {
                    Spacer(minLength: 0)

                    closeButton
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private var sectionHeader: some View {
        HStack(spacing: 8) {
            Text("اعتذروا")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))

            Spacer(minLength: 0)

            Text("الإجمالي: \(responses.count.formatted(.number.locale(.tamrin)))")
                .font(TamrinFont.font(size: 14, weight: .regular))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 4)
    }

    private func row(for response: EventMemberResponseRecord) -> some View {
        MemberRowCard(
            name: response.displayName,
            subtitle: reasonDisplay(response),
            avatarImageUrl: response.avatarUrl
        )
        .accessibilityElement(children: .combine)
    }
}

/// Player registration and manual-payment flow. Payment is intentionally
/// submitted only after the player reviews the destination and confirms from
/// the detail step.
struct RegistrationFlowSheet: View {
    @Bindable var feed: HomeStore
    let occurrence: FeedOccurrence
    var artName: String = "ExerciseArt1"
    var reviewOnly = false
    var onSuccessDismiss: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var step: Step
    /// The window this sheet sits in, for its bottom safe-area strip.
    @State private var hostWindow: HostWindowMetrics?
    @State private var guestNames: [String] = []
    @State private var showGuestSection = false
    /// Card payment through Moyasar. The server's quote for this member's
    /// outstanding seats, fetched when the review step opens; its presence is
    /// what puts the Apple Pay and card buttons on screen. A workspace the
    /// server will not quote never sees either, and the manual transfer flow
    /// below them is untouched.
    @State private var showCardPayment = false
    @State private var cardQuote: CardPaymentQuote?
    /// Whether the member has claimed a seat for themselves. Starts off, so
    /// registering is a deliberate tap on your own card rather than something
    /// that already happened when the sheet opened.
    @State private var includesSelf = false
    /// Set when the member chooses to bring guests without taking a seat: the
    /// request reserves no seat for them and charges them nothing.
    @State private var guestsWithoutSelf = false
    @State private var destination: PaymentDestination?
    @State private var isLoadingDestination = false
    @State private var submitting = false
    @State private var failureMessage: String?
    @State private var copiedMessage: String?
    @State private var joiningWaitlist = false
    @State private var finishedSuccess = false
    /// The exercise asks for approval, so registering sent a request.
    @State private var requestSent = false
    @FocusState private var focusedGuest: Int?

    private enum Step: Hashable {
        case selection
        case paymentMethod
        case details
        case success
        /// Every seat is taken on a session that keeps a queue.
        case waitlistOffer
        /// The queue has been joined.
        case waitlisted
        /// Every seat is taken on a session that closes at capacity.
        case closedAtCapacity
        /// An ended workout in this group is unpaid; registering waits on it.
        case paymentOwed(UUID)
    }

    init(
        feed: HomeStore,
        occurrence: FeedOccurrence,
        artName: String = "ExerciseArt1",
        reviewOnly: Bool = false,
        onSuccessDismiss: (() -> Void)? = nil
    ) {
        self.feed = feed
        self.occurrence = occurrence
        self.artName = artName
        self.reviewOnly = reviewOnly
        self.onSuccessDismiss = onSuccessDismiss
        _step = State(initialValue: reviewOnly ? .paymentMethod : .selection)
    }

    /// The flow's accent, shared by the submit button and the seat marker so
    /// the thing you tick and the thing it enables are visibly one action.
    private static let accent = Color(red: 0.20, green: 0.47, blue: 0.96)

    private var isGuestRequest: Bool { guestsWithoutSelf }

    /// Guests can be switched off, and an approved exercise takes a request
    /// for yourself with guests alongside, never guests on their own.
    private var offersGuestEntry: Bool {
        let settings = occurrence.registrationSettings
        return settings.guestsAllowed && (settings.approvalMode == .auto || includesSelf)
    }
    private var registersWithoutSelf: Bool { guestsWithoutSelf }

    /// Nothing can be submitted until the request has someone in it: either a
    /// seat for the member, or at least one named guest.
    private var canContinue: Bool {
        if !guestsWithoutSelf { return includesSelf }
        return !validGuests.isEmpty
    }
    private var validGuests: [String] {
        guestNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// A follow-up guest request never charges for the already-seated member.
    private var groupSize: Int { (isGuestRequest ? 0 : 1) + validGuests.count }

    private var displayedGroupSize: Int {
        reviewOnly ? max(1, destination?.groupSize ?? 1) : groupSize
    }

    private var payableAmount: Double {
        let price = destination?.pricePerPerson ?? occurrence.price
        return max(0, price) * Double(groupSize)
    }

    /// Review mode uses the immutable amount and group size captured when the
    /// player submitted, not whatever the organizer may configure later.
    private var displayedAmount: Double {
        guard reviewOnly else { return payableAmount }
        return max(0, destination?.pricePerPerson ?? occurrence.price) * Double(displayedGroupSize)
    }

    /// A pending payer has an immutable destination snapshot. A previously
    /// registered player opening the T-40 contribution entry point does not,
    /// so that player is browsing the organizer's current choices instead.
    private var isSubmittedPaymentReview: Bool {
        reviewOnly && destination?.selectedMethod != nil
    }

    /// Title for the step currently on screen — shown by the navigation bar
    /// rather than a hand-drawn header row.
    private var stepTitle: String {
        switch step {
        case .selection: isGuestRequest ? String(localized: "سجّل ضيوفك") : String(localized: "سجّل في الموعد")
        case .paymentMethod: reviewOnly ? String(localized: "وسيلة الدفع") : String(localized: "وسائل الدفع")
        case .details: String(localized: "تفاصيل الدفع")
        case .success: String(localized: "تم")
        case .waitlistOffer, .waitlisted: String(localized: "قائمة الانتظار")
        case .closedAtCapacity: String(localized: "اكتمل العدد")
        case .paymentOwed: String(localized: "عليك قطة سابقة")
        }
    }

    /// Where the bar's leading button goes back to, or nil when it should
    /// close the sheet instead.
    private var backStep: Step? {
        switch step {
        case .selection, .success, .waitlistOffer, .waitlisted, .closedAtCapacity, .paymentOwed: nil
        case .paymentMethod: reviewOnly ? nil : .selection
        case .details: .paymentMethod
        }
    }

    /// The home-indicator strip `fittedSheet` adds to every sheet's height. It
    /// is cancelled below so the submit button's bottom margin is the one this
    /// sheet sets, not that strip plus it.
    private var bottomSafeInset: CGFloat {
        hostWindow?.safeArea.bottom ?? 0
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Every step lays out at its natural height, so the sheet can
                // stop exactly there instead of at a guessed screen fraction.
                Group {
                    switch step {
                    case .selection:
                        selectionStep
                    case .paymentMethod:
                        paymentMethodStep
                    case .details:
                        detailsStep
                    case .success:
                        successStep
                    case .waitlistOffer:
                        waitlistOfferStep
                    case .waitlisted:
                        waitlistedStep
                    case .closedAtCapacity:
                        closedAtCapacityStep
                    case .paymentOwed(let eventId):
                        paymentOwedStep(eventId)
                    }
                }
                .sheetContentHeight()
            }
            .scrollBounceBehavior(.basedOnSize)
            // The content may reach the screen's bottom edge; its own padding
            // is what keeps the last control clear of it. The scroll view also
            // reserves the safe area as a content margin, which is a second
            // helping of the same strip — hence both lines.
            .ignoresSafeArea(.container, edges: .bottom)
            .contentMargins(.bottom, 0, for: .scrollContent)
            .navigationTitle(stepTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if let backStep {
                        Button("رجوع", systemImage: "chevron.backward") {
                            withAnimation(.smooth(duration: 0.3)) { step = backStep }
                        }
                    } else {
                        Button("إغلاق", systemImage: "xmark") {
                            if step == .success { finishSuccess() }
                            else { dismiss() }
                        }
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.3), value: step)
        .overlay(alignment: .top) {
            if let copiedMessage {
                Label(copiedMessage, systemImage: "checkmark.circle.fill")
                    .font(TamrinFont.font(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(TamrinTheme.floatingChrome.opacity(0.92), in: .capsule)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .preferredColorScheme(.dark)
        .fittedSheet(
            minHeight: 300,
            includesNavigationBar: true,
            background: TamrinTheme.sheet,
            extraHeight: -bottomSafeInset
        )
        .onHostWindowChange { hostWindow = $0 }
        .task(id: occurrence.id) {
            // Card is only offered when the server says the workspace can take
            // it. A workspace without a verified Moyasar recipient never sees
            // the button, and the manual flow is unchanged. Asked only in the
            // review step, which is the only place the button can appear.
            guard reviewOnly, CardPayments.isEnabled else { return }
            if case .ready(let quote) = try? await MoyasarPaymentService.shared.startPayment(eventId: occurrence.id) {
                cardQuote = quote
            }
        }
        .sheet(isPresented: $showCardPayment) {
            CardPaymentSheet(eventId: occurrence.id, eventName: occurrence.title) {
                Task {
                    await feed.markCardPaid(for: occurrence)
                    withAnimation { step = .success }
                }
            }
        }
        .task {
            if reviewOnly, destination == nil {
                await loadDestination()
            }
        }
        .alert("تعذر إكمال العملية", isPresented: Binding(
            get: { failureMessage != nil },
            set: { if !$0 { failureMessage = nil } }
        )) {
            Button("حسنًا", role: .cancel) { failureMessage = nil }
        } message: {
            Text(failureMessage ?? "")
                .font(TamrinFont.body)
        }
    }

    private var selectionStep: some View {
        VStack(spacing: 0) {
            Group {
                VStack(spacing: 12) {
                    // The member's own row, drawn as the app's member card so
                    // it is the same object here as on the roster. The circle
                    // on the far side is the seat: empty until it is claimed.
                    Button {
                        Haptics.selection()
                        includesSelf.toggle()
                        if includesSelf { guestsWithoutSelf = false }
                    } label: {
                        MemberRowCard(
                            name: feed.profileName.isEmpty ? String(localized: "أنا") : feed.profileName,
                            subtitle: includesSelf ? String(localized: "اللاعب الأساسي") : String(localized: "اضغط لتحجز مقعدك"),
                            avatarImageData: feed.avatarData,
                            avatarImageUrl: feed.avatarUrl
                        ) {
                            // Palette rendering both ways, so one image can
                            // morph into the other: layer one is the ring
                            // or the tick, layer two the disc behind it.
                            Image(systemName: includesSelf ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(
                                    includesSelf ? Color.white : Color.white.opacity(0.3),
                                    includesSelf ? Self.accent : Color.clear
                                )
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(includesSelf ? .isSelected : [])
                    .accessibilityHint(includesSelf ? String(localized: "يلغي حجز مقعدك") : String(localized: "يحجز مقعدك في الموعد"))

                    if showGuestSection || isGuestRequest {
                        VStack(spacing: 9) {
                            ForEach(guestNames.indices, id: \.self) { index in
                                HStack(spacing: 8) {
                                    TextField("اسم اللاعب الإضافي", text: $guestNames[index])
                                        .font(TamrinFont.font(size: 15, weight: .medium))
                                        .foregroundStyle(.white)
                                        .focused($focusedGuest, equals: index)
                                        .padding(.horizontal, 14)
                                        .frame(height: 48)
                                        // A text field, not a card: it keeps the
                                        // app's capsule input shape.
                                        .background(.white.opacity(0.08), in: .capsule)

                                    Button {
                                        guestNames.remove(at: index)
                                        if guestNames.isEmpty {
                                            showGuestSection = false
                                            guestsWithoutSelf = false
                                        }
                                    } label: {
                                        Image(systemName: "minus")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.red)
                                            .frame(width: 40, height: 40)
                                            .background(.red.opacity(0.12), in: .circle)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("حذف اللاعب")
                                }
                            }

                            Button {
                                guestNames.append("")
                                focusedGuest = guestNames.count - 1
                            } label: {
                                Label("إضافة لاعب آخر", systemImage: "plus")
                                    .font(TamrinFont.font(size: 14, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(.white.opacity(0.07), in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    } else if offersGuestEntry {
                        // One button, two meanings: with a seat claimed it adds
                        // people alongside you, without one it registers them
                        // instead of you.
                        // Same glass row as «تسجيل لاعب يدويًا» on the event
                        // page: this is the app's secondary action shape.
                        Button {
                            showGuestSection = true
                            guestsWithoutSelf = !includesSelf
                            guestNames = [""]
                            focusedGuest = 0
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "person.badge.plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(includesSelf ? String(localized: "بسجل معي أحد") : String(localized: "سجّل ضيف بدونك"))
                                    .font(TamrinFont.font(size: 15, weight: .medium))
                                    .contentTransition(.interpolate)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .padding(.horizontal, 14)
                            .tamrinGlassCard()
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
                .animation(.smooth(duration: 0.32, extraBounce: 0.08), value: includesSelf)
            }

            // Registering is the whole of this sheet now, paid or free: the
            // seat is taken here and the money is settled later from «دفع
            // القطة», which is the only thing that opens the payment steps.
            primaryButton(
                title: String(localized: "تسجيل"),
                color: Self.accent,
                isLoading: submitting,
                isEnabled: canContinue && !submitting
            ) {
                focusedGuest = nil
                register()
            }
        }
    }

    /// Takes the seat. The destination is still loaded first because the
    /// preview and fixture paths read the price from it; the server call it
    /// ends in does not ask for a payment method at all.
    private func register() {
        guard !submitting else { return }
        submitting = true
        Task {
            await loadDestination()
            submitting = false
            guard destination != nil else { return }
            submitRegistration()
        }
    }

    private var paymentMethodStep: some View {
        VStack(spacing: 0) {
            if isLoadingDestination {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("جاري تحميل وسائل الدفع")
                        .font(TamrinFont.font(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
            } else if let destination {
                Group {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(
                            isSubmittedPaymentReview
                                ? String(localized: "راجع الوسيلة التي حوّلت إليها")
                                : (reviewOnly
                                    ? String(localized: "اختر وسيلة الدفع لعرض بياناتها")
                                    : String(localized: "اختر وسيلة الدفع المناسبة لك"))
                        )
                            .font(TamrinFont.font(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.58))
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if destination.status == .free
                            || destination.availablePaymentMethods.isEmpty
                            || (reviewOnly && destination.selectedMethod != nil) {
                            snapshotDestinationRow(destination)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(destination.availablePaymentMethods) { method in
                                    availablePaymentMethodRow(method, in: destination)
                                }
                            }
                        }

                        if destination.status != .free {
                            HStack {
                                Text(isSubmittedPaymentReview ? String(localized: "المبلغ المسجل") : String(localized: "المبلغ المطلوب"))
                                    .font(TamrinFont.font(size: 13, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.55))
                                Spacer()
                                Text(currency(displayedAmount))
                                    .font(TamrinFont.font(size: 18, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .padding(15)
                            .tamrinGlassCard()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            } else {
                Text("تعذر تحميل وسيلة الدفع")
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 64)
            }
        }
    }

    private var detailsStep: some View {
        VStack(spacing: 0) {
            if let destination {
                Group {
                    VStack(spacing: 12) {
                        destinationLogo(destination, size: 66)

                        Text(destinationTitle(destination))
                            .font(TamrinFont.font(size: 20, weight: .bold))
                            .foregroundStyle(.white)

                        if destination.status == .free {
                            Text("هذا الموعد بدون رسوم")
                                .font(TamrinFont.font(size: 15, weight: .medium))
                                .foregroundStyle(.white.opacity(0.62))
                        } else {
                            Text(currency(displayedAmount))
                                .font(TamrinFont.font(size: 27, weight: .bold))
                                .foregroundStyle(.white)
                            if displayedGroupSize > 1 {
                                Text("لعدد \(displayedGroupSize.counted(.player))")
                                    .font(TamrinFont.font(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.48))
                            }
                        }

                        destinationFields(destination)

                        if let provider = destination.provider,
                           !provider.isCash,
                           let openAppTitle = provider.openAppTitle {
                            Button { } label: {
                                HStack(spacing: 10) {
                                    Text(openAppTitle)
                                        .font(TamrinFont.font(size: 15, weight: .bold))
                                    Spacer()
                                    Text("قريبًا")
                                        .font(TamrinFont.font(size: 11, weight: .bold))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.18), in: .capsule)
                                }
                                .foregroundStyle(provider.brandForegroundColor)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(provider.brandColor, in: .rect(cornerRadius: 17, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(true)
                            .accessibilityLabel("\(openAppTitle)، قريبًا")
                            .accessibilityHint("فتح التطبيق غير متاح حاليًا")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }

                if reviewOnly, let cardQuote, destination.status != .free {
                    // Apple Pay first, and one tap from here: the sheet it
                    // opens is Wallet's own, so there is nothing of ours to
                    // put in front of it.
                    if ApplePayButton.isAvailable {
                        ApplePayButton(quote: cardQuote, eventName: occurrence.title) { outcome in
                            handleApplePay(outcome, quote: cardQuote)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                    }

                    Button {
                        showCardPayment = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "creditcard")
                            Text("ادفع بالبطاقة")
                                .font(TamrinFont.font(size: 15, weight: .bold))
                            Spacer()
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(.white, in: .rect(cornerRadius: 17, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }

                // Review is now the paying step: the seat already exists, and
                // this is where its owner says the money is on its way.
                if reviewOnly {
                    primaryButton(
                        title: destination.provider == .cash
                            ? (occurrence.isPast(relativeTo: .now) ? String(localized: "سددت للمشرف") : String(localized: "سأسدد في الملعب"))
                            : String(localized: "حوّلت المبلغ"),
                        color: destination.provider?.brandColor ?? Self.accent,
                        isLoading: submitting,
                        isEnabled: !submitting && destination.selectedMethod != nil
                    ) {
                        guard let method = destination.selectedMethod else { return }
                        declarePayment(using: method)
                    }
                } else {
                    primaryButton(
                        title: destination.status == .free
                            ? (isGuestRequest ? String(localized: "تأكيد الضيوف") : String(localized: "تأكيد التسجيل"))
                            : (destination.provider == .cash ? String(localized: "سأسدد في الملعب") : String(localized: "حوّلت المبلغ")),
                        color: destination.provider?.brandColor ?? Self.accent,
                        isLoading: submitting,
                        isEnabled: !submitting
                    ) {
                        submitRegistration()
                    }
                }
            }
        }
    }

    /// The seats ran out while this sheet was open, and the organizer keeps a
    /// queue. Offered instead of an error, because joining is the useful thing
    /// to do next.
    private var waitlistOfferStep: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 26)

            ZStack {
                Circle().fill(.white.opacity(0.12))
                Image(systemName: "hourglass")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)

            Text("امتلأت المقاعد")
                .font(TamrinFont.font(size: 24, weight: .bold))
                .foregroundStyle(.white)

            Text("انضم لقائمة الانتظار، وإذا اعتذر أحد ينحجز لك مكانه تلقائيًا ويوصلك تنبيه.")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            primaryButton(
                title: joiningWaitlist ? "..." : String(localized: "انضم لقائمة الانتظار"),
                color: TamrinTheme.success,
                foregroundColor: .white
            ) {
                guard !joiningWaitlist else { return }
                joiningWaitlist = true
                Task {
                    let outcome = await feed.joinWaitlist(occurrence)
                    joiningWaitlist = false
                    switch outcome {
                    case .success:
                        Haptics.success()
                        withAnimation(.smooth(duration: 0.3)) { step = .waitlisted }
                    case .failure(let message):
                        Haptics.error()
                        failureMessage = message
                    case .seatsFullOfferWaitlist, .closedAtCapacity, .requested:
                        Haptics.error()
                        failureMessage = String(localized: "تعذر الانضمام لقائمة الانتظار.")
                    case .paymentOwed(let eventId):
                        Haptics.error()
                        withAnimation(.smooth(duration: 0.3)) { step = .paymentOwed(eventId) }
                    }
                }
            }
        }
    }

    private var waitlistedStep: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 26)

            ZStack {
                Circle().fill(TamrinTheme.success)
                Image(systemName: "checkmark")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)

            Text("أنت في قائمة الانتظار")
                .font(TamrinFont.font(size: 24, weight: .bold))
                .foregroundStyle(.white)

            Text("أول ما يتحرر مقعد ينحجز لك ويوصلك تنبيه.")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            primaryButton(title: String(localized: "تم"), color: .white, foregroundColor: .black) {
                dismiss()
            }
        }
    }

    /// This session closes at capacity, so there is no queue to offer.
    private var closedAtCapacityStep: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 26)

            ZStack {
                Circle().fill(.white.opacity(0.12))
                Image(systemName: "lock.fill")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)

            Text("قفل التسجيل")
                .font(TamrinFont.font(size: 24, weight: .bold))
                .foregroundStyle(.white)

            Text("اكتمل عدد اللاعبين، وهذا الموعد يقفل التسجيل عند الاكتمال بدون قائمة انتظار.")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            primaryButton(title: String(localized: "حسنًا"), color: .white, foregroundColor: .black) {
                dismiss()
            }
        }
    }

    /// The server refused because an ended workout here is unpaid. Its name
    /// comes from the loaded feed; without it the sentence still reads.
    private func paymentOwedStep(_ unpaidEventID: UUID) -> some View {
        let unpaid = feed.occurrence(withID: unpaidEventID)
        let message = unpaid.map { String(localized: "ما دفعت قطتك في \($0.title). ادفعها عشان تقدر تسجّل.") }
            ?? String(localized: "ما دفعت قطتك في تمرين سابق. ادفعها عشان تقدر تسجّل.")
        return VStack(spacing: 14) {
            Color.clear.frame(height: 26)

            ZStack {
                Circle().fill(.white.opacity(0.12))
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)

            Text("عليك قطة سابقة")
                .font(TamrinFont.font(size: 24, weight: .bold))
                .foregroundStyle(.white)

            Text(message)
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            Text("إذا حوّلت للمنظم مباشرة، اطلب منه يأكد إنه وصلته.")
                .font(TamrinFont.font(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            primaryButton(title: String(localized: "ادفع الآن"), color: TamrinTheme.success, foregroundColor: .white) {
                // Home swaps its presented workout for the unpaid one, or, when
                // the feed does not hold it, simply closes back to Home where
                // the unpaid workout is listed.
                feed.requestedOccurrenceID = unpaidEventID
                dismiss()
            }

            Button("لاحقاً") { dismiss() }
                .font(TamrinFont.font(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(minHeight: 44)
        }
    }

    private var successStep: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 4)

            ZStack {
                // The flow's own accent, so the seal on the last screen is the
                // colour of the button that got you here.
                Circle().fill(Self.accent)
                Image(systemName: successSymbol)
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 76, height: 76)

            Text(successTitle)
                .font(TamrinFont.font(size: 24, weight: .bold))
                .foregroundStyle(.white)

            Text(successSubtitle)
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            // The slack sits under the seal rather than over it: the news
            // reads from the top of the sheet, and the button keeps its
            // distance from it.
            Color.clear.frame(height: 22)

            primaryButton(title: String(localized: "تم"), color: .white, foregroundColor: .black) {
                finishSuccess()
            }
        }
        .interactiveDismissDisabled(onSuccessDismiss != nil)
        .task {
            guard onSuccessDismiss != nil else { return }
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            finishSuccess()
        }
    }

    /// Used by both the automatic handoff and the button; never dismiss twice.
    private func finishSuccess() {
        guard !finishedSuccess else { return }
        finishedSuccess = true
        onSuccessDismiss?()
        dismiss()
    }

    private func loadDestination() async {
        guard !isLoadingDestination else { return }
        isLoadingDestination = true
        defer { isLoadingDestination = false }

        do {
            let loaded = try await (isGuestRequest
                ? feed.guestPaymentDestination(for: occurrence)
                : feed.paymentDestination(for: occurrence))
            guard loaded.status != .paymentMethodRequired else {
                failureMessage = String(localized: "لم يضف المشرف وسيلة دفع لهذا الموعد بعد.")
                if !reviewOnly { step = .selection }
                return
            }
            destination = loaded
        } catch {
            failureMessage = error.localizedDescription
            if !reviewOnly { step = .selection }
        }
    }

    /// Registering and paying end on the same screen but are no longer the same
    /// event: a seat is granted outright, while a declared transfer is a claim
    /// the organizer still has to confirm.
    private var declaredPayment: Bool { reviewOnly }

    private var successSymbol: String {
        if requestSent { return "paperplane.fill" }
        if declaredPayment {
            return destination?.provider == .cash ? "banknote.fill" : "checkmark"
        }
        return "checkmark"
    }

    private var successTitle: String {
        if declaredPayment { return String(localized: "سُجّل تحويلك") }
        if requestSent { return String(localized: "وصل طلبك") }
        if isGuestRequest { return String(localized: "سُجّل ضيوفك") }
        return String(localized: "أنت في القائمة")
    }

    private var successSubtitle: String {
        if declaredPayment {
            return destination?.provider == .cash
                ? (occurrence.isPast(relativeTo: .now)
                    ? String(localized: "سُجّل سدادك للمشرف، وينتظر تأكيده")
                    : String(localized: "تسدد للمشرف في الملعب، وينتظر تأكيده"))
                : String(localized: "طلبك الآن بانتظار تأكيد وصول القطة من المشرف")
        }
        if requestSent { return String(localized: "يوصلك تنبيه أول ما يقبله المشرف") }
        if isGuestRequest { return String(localized: "أضيف الضيوف إلى قائمة التمرين") }
        return String(localized: "اسمك مسجل في قائمة التمرين")
    }

    /// Apple Pay came back. Authorized is not paid: the funds are held, and
    /// only verify-payment on the server decides whether they are captured and
    /// the seat confirmed. So this asks, and shows whatever the server says.
    private func handleApplePay(_ outcome: CardPaymentOutcome, quote: CardPaymentQuote) {
        switch outcome {
        case .cancelled:
            break
        case .failed(let message):
            Haptics.error()
            failureMessage = message
        case .authorized(let moyasarPaymentId):
            guard !submitting else { return }
            submitting = true
            Task {
                do {
                    let verdict = try await MoyasarPaymentService.shared.verifyUntilSettled(
                        paymentId: quote.paymentId,
                        moyasarPaymentId: moyasarPaymentId
                    )
                    submitting = false
                    switch verdict {
                    case .paid:
                        Haptics.success()
                        await feed.markCardPaid(for: occurrence)
                        withAnimation { step = .success }
                    case .processing:
                        // The hold is real and the webhook will finish it, so
                        // this is a delay to report, not a failure to retry.
                        failureMessage = String(localized: "تأخر التحقق من الدفع. سيتأكد مقعدك تلقائيًا عند وصول التأكيد.")
                    case .failed(let reason):
                        Haptics.error()
                        failureMessage = reason == "amount" || reason == "recipient"
                            ? String(localized: "تعذر التحقق من الدفع. لم يُخصم أي مبلغ.")
                            : String(localized: "لم تنجح عملية الدفع.")
                    }
                } catch {
                    submitting = false
                    failureMessage = ServerErrorMessage.arabic(for: error)
                }
            }
        }
    }

    private func declarePayment(using method: PaymentDestinationMethod) {
        guard !submitting else { return }
        submitting = true
        Task {
            let outcome = await feed.declarePayment(for: occurrence, method: method)
            submitting = false
            switch outcome {
            case .success:
                Haptics.success()
                withAnimation { step = .success }
            case .failure(let message):
                Haptics.error()
                failureMessage = message
            // Declaring a transfer says nothing about seats; the server cannot
            // answer with either of these. Reported rather than ignored.
            case .seatsFullOfferWaitlist, .closedAtCapacity, .paymentOwed, .requested:
                Haptics.error()
                failureMessage = String(localized: "اكتملت المقاعد لهذا الموعد.")
            }
        }
    }

    private func submitRegistration() {
        guard !submitting, step == .details || step == .selection,
              let destination else { return }
        submitting = true
        Task {
            let outcome = if isGuestRequest {
                await feed.addGuests(
                    validGuests,
                    to: occurrence,
                    expectedDestination: destination,
                    withoutSelf: registersWithoutSelf
                )
            } else {
                await feed.submitRegistration(
                    guests: validGuests,
                    for: occurrence,
                    expectedDestination: destination
                )
            }
            submitting = false
            switch outcome {
            case .success:
                Haptics.success()
                step = .success
            case .requested:
                Haptics.success()
                requestSent = true
                step = .success
            case .failure(let message):
                Haptics.error()
                failureMessage = message
            case .seatsFullOfferWaitlist:
                Haptics.impact(.medium)
                withAnimation(.smooth(duration: 0.3)) { step = .waitlistOffer }
            case .closedAtCapacity:
                Haptics.error()
                withAnimation(.smooth(duration: 0.3)) { step = .closedAtCapacity }
            case .paymentOwed(let eventId):
                Haptics.error()
                withAnimation(.smooth(duration: 0.3)) { step = .paymentOwed(eventId) }
            }
        }
    }

    @ViewBuilder
    private func destinationFields(_ destination: PaymentDestination) -> some View {
        if let provider = destination.provider, provider.requiresMobileNumber,
           let mobileNumber = destination.mobileNumber, !mobileNumber.isEmpty {
            paymentValueRow(
                title: String(localized: "رقم الجوال"),
                displayedValue: STCPay.displayForm(mobileNumber),
                copiedValue: mobileNumber,
                copiedLabel: String(localized: "نُسخ رقم الجوال")
            )
        } else if let provider = destination.provider, provider.requiresIBAN {
            if let iban = destination.iban, !iban.isEmpty {
                paymentValueRow(
                    title: "IBAN",
                    displayedValue: groupedIBAN(iban),
                    copiedValue: iban.replacingOccurrences(of: " ", with: "").uppercased(),
                    copiedLabel: String(localized: "نُسخ الآيبان")
                )
            }
            if let accountNumber = destination.accountNumber, !accountNumber.isEmpty {
                paymentValueRow(
                    title: String(localized: "رقم الحساب"),
                    displayedValue: accountNumber,
                    copiedValue: accountNumber,
                    copiedLabel: String(localized: "نُسخ رقم الحساب")
                )
            }
        } else if destination.provider == .cash {
            Label("ادفع المبلغ للمشرف عند وصولك للملعب", systemImage: "person.crop.circle.badge.checkmark")
                .font(TamrinFont.font(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .tamrinGlassCard()
        }
    }

    private func paymentValueRow(
        title: String,
        displayedValue: String,
        copiedValue: String,
        copiedLabel: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(TamrinFont.font(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            HStack(spacing: 10) {
                Text(displayedValue)
                    .font(TamrinFont.font(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .environment(\.layoutDirection, .leftToRight)

                Spacer(minLength: 6)

                Button {
                    copy(copiedValue, message: copiedLabel)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("نسخ \(title)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tamrinGlassCard()
    }

    private func primaryButton(
        title: String,
        color: Color,
        foregroundColor: Color = .white,
        isLoading: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        // The same glass capsule either way — only its tint changes. Disabled
        // is a barely-there wash that still reads as a button; dropping to the
        // untinted glass style instead made it disappear into the sheet, and
        // keeping the accent at full strength made an unpressable button look
        // pressable.
        TamrinActionButton(
            title: title,
            isLoading: isLoading,
            tint: isEnabled ? color : .white.opacity(0.14),
            labelColor: isEnabled ? foregroundColor : .white.opacity(0.4),
            action: action
        )
            .disabled(!isEnabled)
            .animation(.smooth(duration: 0.25), value: isEnabled)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            // The sheet still reserves ~24pt of home-indicator strip beneath
            // the content, so this is the remainder that brings the gap under
            // the button up to the ~26pt its sides sit at. Measured, not
            // guessed: the two margins are meant to read as identical.
            .padding(.bottom, 3)
    }

    private func availablePaymentMethodRow(
        _ method: PaymentDestinationMethod,
        in loadedDestination: PaymentDestination
    ) -> some View {
        Button {
            Haptics.selection()
            destination = loadedDestination.selecting(method)
            step = .details
        } label: {
            TamrinRowCard(
                title: method.provider.displayName,
                subtitle: paymentMethodSubtitle(method)
            ) {
                PaymentProviderLogo(
                    provider: method.provider,
                    size: TamrinRowCard<EmptyView, EmptyView>.leadingSize
                )
                .accessibilityHidden(true)
            } accessory: {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .contentShape(.rect(cornerRadius: TamrinCard.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(method.provider.displayName)
        .accessibilityHint("عرض بيانات وسيلة الدفع")
    }

    private func snapshotDestinationRow(_ destination: PaymentDestination) -> some View {
        Button {
            Haptics.selection()
            step = .details
        } label: {
            HStack(spacing: 14) {
                destinationLogo(destination)

                VStack(alignment: .leading, spacing: 4) {
                    Text(destinationTitle(destination))
                        .font(TamrinFont.font(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(destinationSubtitle(destination))
                        .font(TamrinFont.font(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.52))
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(
                destination.provider?.brandSurfaceColor ?? .white.opacity(0.1),
                in: .rect(cornerRadius: 22, style: .continuous)
            )
            .contentShape(.rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(destinationTitle(destination))
        .accessibilityHint("عرض بيانات وسيلة الدفع")
    }

    private func paymentMethodSubtitle(_ method: PaymentDestinationMethod) -> String {
        switch method.provider.methodType {
        case .cash:
            return String(localized: "الدفع عند الحضور")
        case .mobileWallet:
            guard let mobile = method.mobileNumber, !mobile.isEmpty else {
                return String(localized: "تحويل إلى رقم الجوال")
            }
            return String(localized: "رقم الجوال •••• \(mobile.suffix(4))")
        case .bankAccount:
            guard let iban = method.iban, !iban.isEmpty else { return String(localized: "تحويل بنكي") }
            return "IBAN •••• \(iban.suffix(4))"
        }
    }

    @ViewBuilder
    private func destinationLogo(_ destination: PaymentDestination, size: CGFloat = 52) -> some View {
        if let provider = destination.provider {
            PaymentProviderLogo(provider: provider, size: size)
                .accessibilityHidden(true)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(TamrinTheme.success)
                Image(systemName: "gift.fill")
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }

    private func destinationTitle(_ destination: PaymentDestination) -> String {
        destination.provider?.displayName ?? String(localized: "بدون رسوم")
    }

    private func destinationSubtitle(_ destination: PaymentDestination) -> String {
        guard let provider = destination.provider else { return String(localized: "التسجيل مجاني") }
        switch provider.methodType {
        case .cash: return String(localized: "الدفع عند الحضور")
        case .mobileWallet: return String(localized: "تحويل إلى رقم الجوال")
        case .bankAccount: return String(localized: "تحويل بنكي")
        }
    }

    private func currency(_ amount: Double) -> String {
        let value = amount.formatted(
            .number
                .locale(.tamrin)
                .precision(.fractionLength(0 ... 2))
        )
        return String(localized: "\(value) ر.س")
    }

    private func groupedIBAN(_ value: String) -> String {
        let compact = value.replacingOccurrences(of: " ", with: "").uppercased()
        return stride(from: 0, to: compact.count, by: 4).map { offset in
            let start = compact.index(compact.startIndex, offsetBy: offset)
            let end = compact.index(start, offsetBy: min(4, compact.distance(from: start, to: compact.endIndex)))
            return String(compact[start ..< end])
        }.joined(separator: " ")
    }

    private func copy(_ value: String, message: String) {
        UIPasteboard.general.string = value
        Haptics.success()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            copiedMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard copiedMessage == message else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                copiedMessage = nil
            }
        }
    }
}

#Preview {
    let feed = HomeStore.preview
    return EventDetailView(feed: feed, occurrence: feed.occurrences[0], artName: "ExerciseArt1")
}


/// One square action above the roster: the symbol on top, the label under it,
/// and an optional badge on the symbol's corner. Several of these share a row, so the
/// shape is fixed here rather than at each call site.
extension EnvironmentValues {
    /// Set by the row the tiles share, which knows how many there are.
    @Entry var actionTileCornerRadius: CGFloat = TamrinCard.cornerRadius
}

struct EventActionTile<Badge: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var badge: Badge
    @Environment(\.actionTileCornerRadius) private var cornerRadius

    var body: some View {
        VStack(spacing: 8) {
            // The badge rides on the symbol's corner rather than beside the
            // label: with four tiles in a row, the label needs the full width.
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(height: 24)
                .overlay(alignment: .topTrailing) {
                    badge
                        .fixedSize()
                        .offset(x: 14, y: -8)
                }

            Text(title)
                .font(TamrinFont.font(size: 13, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 88)
        .background(TamrinCard.fill, in: .rect(cornerRadius: cornerRadius, style: .continuous))
        .contentShape(.rect)
    }
}

extension EventActionTile where Badge == EmptyView {
    init(symbol: String, title: String) {
        self.init(symbol: symbol, title: title) { EmptyView() }
    }
}

/// A full-width row rather than a tile, and read like a list row rather than a
/// centred button: what it leads to sits on the leading edge with its symbol,
/// and a chevron on the far side says it opens something. `chevron.forward` so
/// it follows the language's direction instead of always pointing right.
struct EventActionRow: View {
    let symbol: String
    let title: String
    /// Something behind it waits for an answer.
    var needsAttention = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .font(TamrinFont.font(size: 15, weight: .medium))
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 8)

            if needsAttention { AttentionDot() }

            Image(systemName: "chevron.forward")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, 16)
        .tamrinGlassCard()
        .contentShape(.rect)
    }
}

/// Read only by the mask, never by EventDetailView's body. Per-frame position
/// changes cannot rebuild the roster, decode avatars or resolve the lineup.
@Observable
private final class EventDetailFrostPosition {
    var top: CGFloat = 300
}

private struct EventDetailFrostMask: View {
    let position: EventDetailFrostPosition
    let lead: CGFloat
    let fadeHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: max(position.top - lead, 0))
            LinearGradient(colors: [.black.opacity(0), .black],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: fadeHeight)
            Color.black
        }
    }
}

/// Keep the native glass untinted so each control adapts to the artwork beneath it.
struct ExerciseChromeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
    }
}
