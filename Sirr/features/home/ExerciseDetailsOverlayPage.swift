import SwiftUI
import UIKit

/// The group-level details that sit behind one occurrence. This is presented
/// inside EventDetailView's translucent in-tree overlay so the exercise art
/// remains visible beneath the page, like the declined-responses surface.
struct ExerciseDetailsOverlayPage: View {
    @Bindable var feed: HomeStore
    let occurrence: FeedOccurrence?
    let teamID: UUID
    /// The page's moving shell ignores the safe area so its silhouette reaches
    /// the physical display corners. Preserve the host's original top inset so
    /// the header itself still clears the status bar and Dynamic Island.
    let screenTopInset: CGFloat
    /// The host's side insets, for the same reason: on iPhone Duo's cover
    /// screen one side holds the camera and the vertical bar.
    var screenSideInsets = EdgeInsets()
    let onLeave: () -> Void
    let onClose: () -> Void

    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @State private var memberInDetails: FeedTeamMember?
    @State private var showsTemplateEditor = false

    /// False until the group's members and payment destinations have been
    /// asked for. Home's launch request does not carry either, so before this
    /// turns true the two sections below have nothing to show — and saying
    /// «تعذر تحميل» then is a lie: nothing has been attempted yet.
    @State private var hasLoadedGroupDetails = false
    @State private var showsLeaveConfirm = false
    @State private var isLeaving = false
    @State private var leaveError: String?
    @State private var showsDeleteConfirm = false
    @State private var showsSkipSheet = false
    /// The member the organizer asked to remove from the group, until he
    /// confirms or backs out.
    @State private var memberAwaitingRemoval: FeedTeamMember?
    @State private var removalError: String?

    /// The editor refreshes HomeStore before it dismisses. Reading the event
    /// back by id keeps this still-present details page in sync instead of
    /// continuing to render the immutable navigation snapshot it opened with.
    private var currentOccurrence: FeedOccurrence? {
        guard let occurrence else { return nil }
        return feed.allOccurrences.first { $0.id == occurrence.id } ?? occurrence
    }

    private var team: FeedTeam? {
        feed.teams.first { $0.id == teamID }
    }

    /// What the delete and leave confirmations call this exercise when its
    /// workspace has not loaded yet.
    private var exerciseTitle: String { team?.name ?? String(localized: "التمرين") }
    private var groupTitle: String { team?.name ?? String(localized: "المجموعة") }

    private var usesFootballFeatures: Bool {
        LineupSportStyle(sport: team?.sport).usesFootballFeatures
    }
    private var usesRatings: Bool { LineupSportStyle(sport: team?.sport).usesRatings }

    private var plans: [FeedPlan] {
        feed.plans(for: teamID)
    }

    /// Only use a template that produced this occurrence. Production may hold
    /// one synthesized plan from another upcoming date; borrowing its time or
    /// coordinates here would make this page confidently show the wrong venue.
    private var plan: FeedPlan? {
        guard let currentOccurrence else { return nil }
        if let exact = plans.first(where: { $0.sourceEventID == currentOccurrence.id }) {
            return exact
        }
        if let templateID = currentOccurrence.templateId,
           let template = plans.first(where: { $0.sourceTemplateID == templateID }) {
            return template
        }
        return nil
    }

    private var members: [FeedTeamMember] {
        feed.members(for: teamID).sorted(by: FeedTeamMember.nameComesBefore)
    }

    private var memberCount: Int {
        members.isEmpty ? (team?.memberCount ?? 0) : members.count
    }

    private var isOwner: Bool {
        feed.isOwner(ofTeamID: teamID)
    }

    /// A historical occurrence is an immutable receipt of what happened. The
    /// main-template editor is therefore offered only from the live/current
    /// occurrence, where there is still a future template to change.
    private var canEditTemplate: Bool {
        isOwner && currentOccurrence.map { !$0.isPast() } == true
    }

    /// A date already called off cannot be called off again, and a date that
    /// has happened is a receipt rather than a plan.
    private var canSkipOccurrence: Bool {
        isOwner && currentOccurrence.map { !$0.isPast() } == true && currentOccurrence?.isCancelled == false
    }

    private var paymentMethods: [PaymentMethodRecord] {
        guard isOwner else { return [] }
        guard let currentOccurrence else { return feed.methods(for: teamID) }
        guard !currentOccurrence.paymentMethodIds.isEmpty else { return [] }
        let availableByID = Dictionary(
            uniqueKeysWithValues: feed.methods(for: teamID).map { ($0.id, $0) }
        )
        return currentOccurrence.paymentMethodIds.compactMap { availableByID[$0] }
    }

    private var dayText: String {
        guard let currentOccurrence else { return "" }
        guard currentOccurrence.isRecurring,
              let plan,
              !plan.weekdays.isEmpty else {
            return currentOccurrence.startAt.arabicDay
        }
        return plan.weekdays.compactMap(weekdayName).joined(separator: AppLanguage.isArabic ? "، " : ", ")
    }

    private var timeText: String {
        guard let currentOccurrence else { return "" }
        guard let plan else { return currentOccurrence.startAt.arabicTime }
        return "\(plan.startTime.arabicTime) – \(plan.endTime.arabicTime)"
    }

    private var currency: String {
        plan?.currency ?? String(localized: "ر.س")
    }

    private var playerShare: Double {
        plan?.price ?? currentOccurrence?.price ?? 0
    }

    private var templateCapacity: Int {
        plan?.capacity ?? currentOccurrence?.capacity ?? 0
    }

    private var venueName: String {
        guard let currentOccurrence else { return "" }
        let templateVenue = plan?.locationName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !templateVenue.isEmpty { return templateVenue }
        let occurrenceVenue = currentOccurrence.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return occurrenceVenue
    }

    private var directionsDestination: EventDirectionsDestination {
        EventDirectionsDestination(
            latitude: plan?.latitude ?? currentOccurrence?.latitude,
            longitude: plan?.longitude ?? currentOccurrence?.longitude,
            name: venueName
        )
    }

    private var hasDirections: Bool {
        directionsDestination.coordinate != nil || directionsDestination.query != nil
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                if currentOccurrence != nil {
                    templateSection
                } else {
                    Text("لا يوجد موعد")
                        .font(TamrinFont.body)
                        .foregroundStyle(.white.opacity(0.75))
                }
                // People waiting to be let into the group, where the red dot
                // on the details button leads. Above the members: answering
                // one moves him down into that list. Empty for a member.
                JoinRequestsSection(feed: feed, teamID: teamID)
                membersSection

                if isOwner {
                    paymentMethodsSection
                } else if playerShare > 0 {
                    participantPaymentSection
                }
            }
            .animatesJoinRequests(feed: feed, teamID: teamID)
            .padding(.horizontal, 20)
            .padding(.leading, screenSideInsets.leading)
            .padding(.trailing, screenSideInsets.trailing)
            .padding(.top, 8)
            .padding(.bottom, 44)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            topBar.padding(.top, screenTopInset)
        }
        // iPhone Duo's cover screen: the bar's buttons would sit under the
        // camera, so the system places them in its vertical bar instead. The
        // page that drew this overlay steps its own items aside meanwhile.
        .toolbar {
            if hasVerticalBar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .primaryAction) { optionsMenu }
            }
        }
        .task {
            await feed.loadGroupDetails(teamID)
            hasLoadedGroupDetails = true
            // Before the editor can open, so it shows the saved venue link.
            if let eventID = currentOccurrence?.id { await feed.loadMapLink(for: eventID) }
        }
        .alert("حذف «\(exerciseTitle)»؟", isPresented: $showsDeleteConfirm) {
            Button("حذف التمرين", role: .destructive) {
                feed.deleteTeam(teamID)
                onClose()
            }
            Button("تراجع", role: .cancel) {}
        } message: {
            Text("بيُحذف التمرين وكل مواعيده وأعضائه وطرق الدفع من عندك. تقدر تنشئ تمرينًا جديدًا أي وقت.")
        }
        .alert("الخروج من «\(groupTitle)»؟", isPresented: $showsLeaveConfirm) {
            Button("الخروج من التمرين", role: .destructive) {
                guard !isLeaving else { return }
                isLeaving = true
                Task {
                    do {
                        try await feed.leaveTeam(teamID)
                        isLeaving = false
                        Haptics.success()
                        onLeave()
                    } catch {
                        isLeaving = false
                        leaveError = ServerErrorMessage.arabic(for: error)
                        Haptics.error()
                    }
                }
            }
            Button("تراجع", role: .cancel) {}
        } message: {
            // A group that asks for approval does not simply take him back:
            // there the invite code only sends its admin a request.
            Text(feed.joinPolicy(for: teamID) == .approval
                 ? String(localized: "ستغادر المجموعة بالكامل، وتختفي تمارينها من عندك. الرجوع لها يحتاج موافقة المشرف.")
                 : String(localized: "ستغادر المجموعة بالكامل، وتختفي تمارينها من عندك. تقدر ترجع للمجموعة برمز الدعوة."))
        }
        .alert(
            "إزالة \(memberAwaitingRemoval?.displayName ?? String(localized: "اللاعب")) من المجموعة؟",
            isPresented: Binding(
                get: { memberAwaitingRemoval != nil },
                set: { if !$0 { memberAwaitingRemoval = nil } }
            ),
            presenting: memberAwaitingRemoval
        ) { member in
            Button("إزالة من المجموعة", role: .destructive) { removeFromGroup(member) }
            Button("تراجع", role: .cancel) {}
        } message: { _ in
            Text(feed.joinPolicy(for: teamID) == .approval
                 ? String(localized: "بيطلع من المجموعة كلها ومن مواعيدها القادمة. ما يرجع إلا بموافقتك.")
                 : String(localized: "بيطلع من المجموعة كلها ومن مواعيدها القادمة. يقدر يرجع برمز الدعوة."))
        }
        .alert("تعذرت إزالة اللاعب", isPresented: Binding(
            get: { removalError != nil },
            set: { if !$0 { removalError = nil } }
        )) {
            Button("حسنًا", role: .cancel) { removalError = nil }
        } message: {
            Text(removalError ?? String(localized: "حاول مرة أخرى."))
        }
        .alert("تعذر الخروج من التمرين", isPresented: Binding(
            get: { leaveError != nil },
            set: { if !$0 { leaveError = nil } }
        )) {
            Button("حسنًا", role: .cancel) { leaveError = nil }
        } message: {
            Text(leaveError ?? String(localized: "حاول مرة أخرى."))
        }
        // Pull still does the full refresh, occurrences and rosters included.
        .refreshable { await feed.loadTeamData(teamID) }
        .sheet(isPresented: $showsSkipSheet) {
            AdminSkipEventSheet { reasonCode, reasonText in
                guard let currentOccurrence else { return }
                // EventResponseFlow renders whatever this throws, through
                // ServerErrorMessage, so the failure is reported where the
                // person is already looking rather than behind a second alert.
                if case .failure(let message) = await feed.skip(
                    currentOccurrence,
                    reasonCode: reasonCode,
                    reasonText: reasonText
                ) {
                    throw NSError(
                        domain: "ExerciseDetailsOverlayPage.Skip",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )
                }
            }
        }
        .sheet(item: $memberInDetails) { member in
            let player = rosterShape(of: member)
            PlayerDetailsSheet(
                member: player,
                avatarImageData: member.id == feed.currentUserID ? feed.avatarData : nil,
                share: 0,
                loadRating: usesRatings && player.userId != nil
                    ? { try await feed.playerRating(for: player) }
                    : nil,
                submitRating: usesRatings && feed.canRate(player)
                    ? { try await feed.submitPlayerRating($0, for: player) }
                    : nil,
                ratingSport: feed.currentRatingSport
            )
        }
        .fullScreenCover(isPresented: $showsTemplateEditor) {
            if let currentOccurrence {
            EditExerciseTemplateSheet(
                feed: feed,
                isPresented: $showsTemplateEditor,
                teamID: teamID,
                eventID: currentOccurrence.id,
                templateID: currentOccurrence.templateId,
                existingPaymentMethodIDs: currentOccurrence.paymentMethodIds,
                initialSymbol: team?.symbol ?? "figure.soccer",
                teamColor: team?.color ?? .blue,
                initialPlan: editorPlan
            )
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .colorScheme(.dark)
    }

    private var topBar: some View {
        ZStack {
            Text("تفاصيل التمرين")
                .font(TamrinFont.font(size: 17, weight: .bold))
                .foregroundStyle(.white)

            // Close sits where the exercise page's back button was (leading)
            // and the options menu where its details button was (trailing),
            // so the page opens with each control in the place it was tapped.
            if !hasVerticalBar {
                HStack {
                    closeButton
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)

                    Spacer(minLength: 0)

                    optionsMenu
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.regular)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.leading, screenSideInsets.leading)
        .padding(.trailing, screenSideInsets.trailing)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.12)
            }
            .mask {
                LinearGradient(
                    colors: [.black, .black, .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea(edges: .top)
        }
    }

    private var closeButton: some View {
        Button {
            onClose()
        } label: {
            Label("إغلاق", systemImage: "xmark")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .frame(
                    width: TamrinControlMetrics.glassIconContent,
                    height: TamrinControlMetrics.glassIconContent
                )
        }
        .accessibilityLabel("إغلاق تفاصيل التمرين")
        .disabled(isLeaving)
    }

    private var optionsMenu: some View {
        Menu {
            if isOwner {
                if canEditTemplate {
                    Button("تعديل التمرين", systemImage: "pencil") {
                        Haptics.impact(.light)
                        showsTemplateEditor = true
                    }
                }
                if canSkipOccurrence {
                    Button("تخطي هذا الموعد", systemImage: "forward.end.fill") {
                        Haptics.impact(.light)
                        showsSkipSheet = true
                    }
                }
                Button("حذف التمرين", systemImage: "trash", role: .destructive) {
                    showsDeleteConfirm = true
                }
            } else {
                Button("الخروج من التمرين", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    showsLeaveConfirm = true
                }
            }
        } label: {
            Group {
                if isLeaving {
                    ProgressView().tint(.white)
                } else {
                    Label("خيارات التمرين", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .frame(width: TamrinControlMetrics.glassIconContent,
                   height: TamrinControlMetrics.glassIconContent)
        }
        .accessibilityLabel("خيارات التمرين")
        .accessibilityHint(isOwner ? String(localized: "تعديل التمرين أو حذفه") : String(localized: "الخروج من التمرين"))
        .disabled(isLeaving)
    }

    private var templateSection: some View {
        ExerciseDetailsSection(title: "قالب التمرين", showsContainer: false) {
            VStack(spacing: 10) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ExerciseDetailStat(
                        symbol: "calendar",
                        value: dayText,
                        title: String(localized: "يوم التمرين")
                    )
                    ExerciseDetailStat(
                        symbol: "clock.fill",
                        value: timeText,
                        title: String(localized: "وقت التمرين")
                    )
                    ExerciseDetailStat(
                        symbol: "person.fill",
                        value: playerShare == 0
                            ? String(localized: "مجاني")
                            : "\(playerShare.cleanAmount) \(currency)",
                        title: String(localized: "قطة كل لاعب")
                    )
                    ExerciseDetailStat(
                        symbol: "person.2.fill",
                        value: templateCapacity.counted(.player),
                        title: String(localized: "سعة التمرين")
                    )
                }

                venueRow
            }
        }
    }

    @ViewBuilder
    private var venueRow: some View {
        if hasDirections {
            Menu {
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
                ExerciseDetailInfoRow(
                    symbol: "sportscourt.fill",
                    title: String(localized: "الملعب"),
                    value: venueName.isEmpty ? String(localized: "غير محدد") : venueName,
                    showsDisclosure: true
                )
            }
            .accessibilityLabel(venueName.isEmpty ? String(localized: "الاتجاهات") : String(localized: "الاتجاهات إلى \(venueName)"))
            .accessibilityHint("يفتح قائمة تطبيقات الخرائط")
        } else {
            ExerciseDetailInfoRow(
                symbol: "sportscourt.fill",
                title: String(localized: "الملعب"),
                value: venueName.isEmpty ? String(localized: "غير محدد") : venueName
            )
        }
    }

    @ViewBuilder
    private var membersSection: some View {
        ExerciseDetailsSection(
            title: "الأعضاء",
            // Counted the way Arabic counts, so 2 reads «عضوان» and 32 reads
            // «32 عضو» rather than a number bolted onto a plural.
            caption: members.isEmpty ? nil : members.count.counted(.member),
            showsContainer: false
        ) {
            if members.isEmpty, !hasLoadedGroupDetails {
                loadingRow("يجهّز قائمة الأعضاء…")
            } else if members.isEmpty {
                Text(memberCount > 0
                     ? String(localized: "تعذر تحميل قائمة الأعضاء الآن. اسحب لتحديث الصفحة.")
                     : String(localized: "ما انضم أحد إلى التمرين بعد."))
                    .font(TamrinFont.subheadline)
                    .foregroundStyle(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(members) { member in
                        MemberRowCard(
                            name: member.displayName,
                            subtitle: member.isPending
                                ? String(localized: "بانتظار الانضمام")
                                : (member.role == .admin ? String(localized: "مشرف التمرين") : String(localized: "عضو")),
                            avatarImageData: member.id == feed.currentUserID ? feed.avatarData : nil,
                            avatarImageUrl: member.avatarUrl,
                            // The organizer's disc is the same neutral one
                            // everybody else gets. The crown beside the row
                            // already says who he is, and tinting the avatar as
                            // well said it twice — the second time in a colour
                            // that pulled the eye to the one row nobody needs
                            // to find.
                            avatarTint: .white.opacity(0.28),
                            avatarForeground: .white
                        ) {
                            HStack(spacing: 6) {
                                if member.role == .admin {
                                    Image(systemName: "crown.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white.opacity(0.5))
                                } else if member.isPending {
                                    Image(systemName: "clock")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.orange)
                                }
                                if isOwner, member.role != .admin, member.id != feed.currentUserID {
                                    memberMenu(for: member)
                                }
                            }
                        }
                        .contentShape(.rect)
                        .onTapGesture { memberInDetails = member }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("يفتح تفاصيل اللاعب وتقييمه")
                        .accessibilityAction { memberInDetails = member }
                    }
                }
            }
        }
    }

    /// The same ellipsis the exercise roster puts on a seat, here for the
    /// group itself: the organizer's way to take someone out of it for good.
    private func memberMenu(for member: FeedTeamMember) -> some View {
        Menu {
            Button("تفاصيل اللاعب", systemImage: "info.circle") {
                memberInDetails = member
            }
            Button("إزالة اللاعب من المجموعة", systemImage: "person.badge.minus", role: .destructive) {
                memberAwaitingRemoval = member
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: TamrinControlMetrics.touchTarget, height: TamrinControlMetrics.touchTarget)
                .contentShape(.rect)
        }
        .accessibilityLabel("خيارات \(member.displayName)")
    }

    private func removeFromGroup(_ member: FeedTeamMember) {
        Task {
            if let failure = await feed.removeMember(member.id, from: teamID) {
                Haptics.error()
                removalError = failure
            } else {
                Haptics.success()
            }
        }
    }

    /// What a section shows while its data is still on its way. Deliberately
    /// the same shape as the text it replaces, so the section does not change
    /// height when the answer arrives.
    private func loadingRow(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(.white.opacity(0.58))
            Text(title)
                .font(TamrinFont.subheadline)
                .foregroundStyle(.white.opacity(0.58))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var paymentMethodsSection: some View {
        ExerciseDetailsSection(title: "طرق الدفع", showsContainer: false) {
            if currentOccurrence != nil && playerShare == 0 {
                Label("هذا التمرين مجاني ولا يحتاج إلى طريقة دفع.", systemImage: "checkmark.circle.fill")
                    .font(TamrinFont.subheadline)
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if paymentMethods.isEmpty, !hasLoadedGroupDetails,
                      !(currentOccurrence?.paymentMethodIds ?? []).isEmpty {
                loadingRow("يجهّز طريقة الدفع…")
            } else if paymentMethods.isEmpty {
                Text(currentOccurrence == nil ? String(localized: "لا توجد وسائل دفع محفوظة.")
                     : (currentOccurrence?.paymentMethodIds ?? []).isEmpty
                     ? String(localized: "لا توجد طريقة دفع مرتبطة بهذا الموعد.")
                     : String(localized: "تعذر تحميل طريقة الدفع المرتبطة بهذا الموعد الآن."))
                    .font(TamrinFont.subheadline)
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 8) {
                    ForEach(paymentMethods) { method in
                        TamrinRowCard(
                            title: method.provider.displayName,
                            subtitle: method.provider == .cash
                                ? String(localized: "الدفع في الملعب")
                                : method.maskedSummary
                        ) {
                            PaymentProviderLogo(
                                provider: method.provider,
                                size: TamrinRowCard<EmptyView, EmptyView>.leadingSize
                            )
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var participantPaymentSection: some View {
        ExerciseDetailsSection(title: "الدفع", showsContainer: false) {
            HStack(spacing: 12) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.10), in: .circle)

                Text("تظهر لك تفاصيل التحويل الآمنة ضمن خطوات التسجيل في هذا الموعد.")
                    .font(TamrinFont.font(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func weekdayName(_ value: Int) -> String? {
        [
            1: String(localized: "الأحد"), 2: String(localized: "الاثنين"),
            3: String(localized: "الثلاثاء"), 4: String(localized: "الأربعاء"),
            5: String(localized: "الخميس"), 6: String(localized: "الجمعة"),
            7: String(localized: "السبت")
        ][value]
    }

    private var editorPlan: PlanDraft {
        guard let currentOccurrence else { return feed.newSessionDraft(for: teamID) }
        if var draft = feed.editDraft(for: currentOccurrence) {
            // The workspace is the exercise identity. Repair any historical
            // drift between its name and the event before presenting one field.
            draft.name = team?.name ?? draft.name
            return draft
        }

        let calendar = Calendar(identifier: .gregorian)
        var draft = PlanDraft()
        draft.name = team?.name ?? currentOccurrence.title
        draft.weekdays = Set(plan?.weekdays ?? [calendar.component(.weekday, from: currentOccurrence.startAt)])
        draft.startTime = plan?.startTime ?? currentOccurrence.startAt
        draft.endTime = plan?.endTime
            ?? currentOccurrence.endAt
            ?? calendar.date(byAdding: .hour, value: 1, to: currentOccurrence.startAt)
            ?? currentOccurrence.startAt
        draft.locationName = venueName
        draft.locationAddress = plan?.locationAddress ?? ""
        draft.latitude = plan?.latitude ?? currentOccurrence.latitude ?? draft.latitude
        draft.longitude = plan?.longitude ?? currentOccurrence.longitude ?? draft.longitude
        draft.capacity = templateCapacity
        draft.capacityPolicy = plan?.capacityPolicy ?? currentOccurrence.capacityPolicy
        draft.totalVenueCost = plan?.totalVenueCost
            ?? (currentOccurrence.price * Double(max(currentOccurrence.capacity, 1)))
        draft.paymentMethods = plan?.paymentMethods ?? []
        draft.scheduleKind = currentOccurrence.isRecurring ? .recurring : .oneOff
        draft.oneOffDate = currentOccurrence.startAt
        return draft
    }

    private func openDirections(_ provider: EventDirectionsProvider) {
        Haptics.impact(.light)
        Task {
            var destination = directionsDestination
            if provider == .hudhud, let eventID = currentOccurrence?.id {
                destination.mapLink = await feed.loadMapLink(for: eventID)
            }
            guard let url = provider.url(for: destination) else { return }
            await UIApplication.shared.open(url)
        }
    }

    private func rosterShape(of member: FeedTeamMember) -> FeedMember {
        FeedMember(
            id: member.id,
            name: member.displayName,
            status: .registered,
            userId: member.id,
            avatarUrl: member.avatarUrl,
            position: member.position
        )
    }
}

private struct ExerciseDetailsSection<Content: View>: View {
    let title: LocalizedStringKey
    var caption: String?
    var showsContainer = true
    @ViewBuilder var content: Content

    @ViewBuilder
    var body: some View {
        if showsContainer {
            sectionContent
                .padding(16)
                .tamrinGlassCard()
        } else {
            sectionContent
        }
    }

    private var sectionContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(TamrinFont.font(size: 17, weight: .bold))
                    .foregroundStyle(.white)

                Spacer(minLength: 8)

                if let caption {
                    Text(caption)
                        .font(TamrinFont.font(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
            }

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExerciseDetailStat: View {
    let symbol: String
    let value: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))

            // Label first, answer under it: the tile is read as a question
            // being answered, and the four of them line up down the same
            // column so the eye can run the answers without re-reading which
            // is which. The same order the pitch row below already uses.
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TamrinFont.font(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
                Text(value)
                    .font(TamrinFont.font(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .padding(14)
        .background(
            .white.opacity(0.08),
            in: .rect(cornerRadius: 20, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }
}

private struct ExerciseDetailInfoRow: View {
    let symbol: String
    let title: String
    let value: String
    var showsDisclosure = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                // The same weight of white the day and time icons carry: one
                // accent among a page of neutral glyphs reads as a status
                // rather than as an icon.
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.10), in: .circle)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TamrinFont.font(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.55))
                Text(value)
                    .font(TamrinFont.font(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }

            Spacer(minLength: 8)

            if showsDisclosure {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.48))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 60)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 20, style: .continuous))
        .contentShape(.rect)
    }
}
