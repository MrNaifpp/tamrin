import Combine
import SwiftUI

/// Who this player is on this exercise. The sheet opens on the player
/// themselves — photo, position and name, no chrome above it — and everything
/// anyone might act on follows underneath.
///
/// Two audiences read the same sheet. Everyone sees who the player is and how
/// the group rates him; only the organizer sees the money.
struct PlayerDetailsSheet: View {
    let member: FeedMember
    /// A photo already in memory — mine, before its upload has landed.
    var avatarImageData: Data?
    /// What this player owes for the exercise; 0 for a free one.
    let share: Double
    /// 1-based position in the roster: who took the third seat, and so on.
    var seatNumber: Int?
    /// The share and its status are the organizer's business. Everyone else
    /// reads the sheet without them, including the player themselves.
    var showsPayment: Bool = false
    /// Reading and writing this player's rating. A guest has neither. My own
    /// sheet has a reader but no writer, so it shows the anonymous average
    /// without ever offering self-rating.
    ///
    /// `@MainActor` is not decoration: `HomeStore` is main-actor isolated, and
    /// handing these out as non-isolated closures made every call hop actors
    /// with a captured store and member. That corrupted the context — writes
    /// silently did nothing, then the submit segfaulted. `onRemind` below was
    /// already declared this way for the same reason.
    var loadRating: (@MainActor () async throws -> PlayerRatingSummary)?
    var submitRating: (@MainActor (PlayerRatingScores) async throws -> SubmitRatingResult)?
    /// The sport the rating above belongs to: the group's.
    var ratingSport: RatingSport = .football
    /// Who put this player on the list when it was not himself, already
    /// worded the way his row says it («سجّله فلان», «سجّله المشرف», or «ضيف»
    /// when the member can no longer be named). A guest has no account of his
    /// own, so this is the only thing that ties him to anyone.
    var registeredByLine: String?
    /// Nil hides the reminder button — a free exercise, a player with no
    /// account to reach, or a viewer who is not the organizer.
    var onRemind: (@MainActor () async -> HomeStore.PaymentReminderOutcome)?
    /// What removing this person means where the sheet was opened from: out of
    /// this exercise, or out of the group entirely.
    var removeTitle: String = String(localized: "إزالة اللاعب من التمرين")
    /// Nil for a member who is not the organizer's to remove.
    var onRemove: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    /// A teammate's published card, fetched from `member.playerCardURL`.
    @State private var remoteCard: UIImage?
    /// Seeded from the roster so a reminder sent before this sheet was opened
    /// — or from another device — still holds the button closed.
    @State private var cooldownEndsAt: Date?
    @State private var justSent = false
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var now = Date()

    // Rating
    @State private var rating: PlayerRatingSummary?
    @State private var isLoadingRating = true
    @State private var ratingLoadFailed = false
    @State private var draft: PlayerRatingDraft?
    /// Keeps the locked look for a beat after my first rating of him lands,
    /// so the numbers are seen arriving rather than found already there.
    @State private var holdsLock = false
    /// Whether this sheet is narrow enough for the card to come in close on
    /// the attribute being set. The rating sheet is told, and repeats what
    /// the card says when the card stays too far to be read.
    @State private var cardComesClose = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Shown once, ahead of the first rating anyone gives.
    ///
    /// A wrong mental model here produces wrong numbers rather than a confused
    /// user — someone who believes his score is published rates politely, and
    /// someone who believes he is judging against professionals rates the whole
    /// group in the thirties. Neither can be taken back out of the average
    /// afterwards, so the explaining has to come first.
    @State private var isRatingOnboardingOpen = false
    @State private var detent: PresentationDetent = .large

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(
        member: FeedMember,
        avatarImageData: Data? = nil,
        share: Double,
        seatNumber: Int? = nil,
        showsPayment: Bool = false,
        loadRating: (@MainActor () async throws -> PlayerRatingSummary)? = nil,
        submitRating: (@MainActor (PlayerRatingScores) async throws -> SubmitRatingResult)? = nil,
        ratingSport: RatingSport = .football,
        registeredByLine: String? = nil,
        removeTitle: String = String(localized: "إزالة اللاعب من التمرين"),
        onRemind: (@MainActor () async -> HomeStore.PaymentReminderOutcome)? = nil,
        onRemove: (() -> Void)? = nil
    ) {
        self.member = member
        self.avatarImageData = avatarImageData
        self.share = share
        self.seatNumber = seatNumber
        self.showsPayment = showsPayment
        self.removeTitle = removeTitle
        self.loadRating = loadRating
        self.submitRating = submitRating
        self.ratingSport = ratingSport
        self.registeredByLine = registeredByLine
        self.onRemind = onRemind
        self.onRemove = onRemove
        _cooldownEndsAt = State(
            initialValue: member.paymentReminderSentAt?.addingTimeInterval(Self.cooldown)
        )
    }

    /// Long enough that a second tap is a decision, short enough to still be
    /// useful on the day of the exercise.
    private static let cooldown: TimeInterval = 3600

    private var paymentTile: (value: String, caption: String, symbol: String, tint: Color) {
        switch member.status {
        case .registered:
            return (String(localized: "مسدّدة"), String(localized: "حالة القطة"), "checkmark.seal.fill", TamrinTheme.brandGreen)
        case .awaitingPayment:
            return (String(localized: "لم تُدفع"), String(localized: "حالة القطة"), "banknote", .orange)
        case .paymentPending:
            return (String(localized: "بانتظار تأكيدك"), String(localized: "حالة القطة"), "hourglass", .orange)
        case .waitlisted:
            return (String(localized: "في الانتظار"), String(localized: "مكانه بالقائمة"), "person.badge.clock.fill", .orange)
        }
    }

    private var canViewRating: Bool { loadRating != nil }
    private var canSubmitRating: Bool { submitRating != nil }
    /// Only a position of this group's sport can weigh a rating here.
    private var ratingPosition: PlayerPosition? {
        PlayerPosition.exact(from: positionText).flatMap { $0.sport == ratingSport ? $0 : nil }
    }

    /// The freshly fetched position wins over the roster's copy, which may be
    /// a screen old.
    private var positionText: String {
        let fetched = rating?.position.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fetched.isEmpty ? member.position : fetched
    }

    private var remaining: TimeInterval {
        guard let cooldownEndsAt else { return 0 }
        return max(cooldownEndsAt.timeIntervalSince(now), 0)
    }

    private var isCoolingDown: Bool { remaining > 0 }

    /// mm:ss — a countdown the organizer can watch, rather than a static
    /// "try later" that gives no idea how much later.
    private var remainingText: String {
        let total = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var cardPortrait: UIImage? {
        PlayerCardLibrary.shared.portrait(for: member.userId) ?? remoteCard
    }

    private var editingCard: Bool { draft?.hasCard == true }

    private static let ground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.12, alpha: 1)
            : UIColor(white: 0.9, alpha: 1)
    })

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    details(in: viewport.size)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(editingCard)
                .scrollClipDisabled()
                .coordinateSpace(name: "player-details-viewport")
                // Retain the bar's layout while its action fades out. Removing
                // the bar would shift the card before the zoom starts.
                .toolbar(.visible, for: .navigationBar)
                .toolbarBackground(editingCard ? .hidden : .automatic, for: .navigationBar)
                .animation(.smooth(duration: 0.3), value: justSent)
                .animation(.smooth(duration: 0.28), value: errorMessage)
                .animation(.smooth(duration: 0.3), value: rating?.ratingsCount)
                .onReceive(ticker) { now = $0 }
                // Kept current through a fold or a turn in the middle of a
                // rating, not only read when the flow opens.
                .onChange(of: Self.closeUpFits(width: viewport.size.width), initial: true) { _, fits in
                    cardComesClose = fits
                    draft?.cardComesClose = fits
                }
                .task { await fetchRating() }
                .task(id: member.playerCardURL) {
                    guard PlayerCardLibrary.shared.portrait(for: member.userId) == nil,
                          let raw = member.playerCardURL, let url = URL(string: raw) else { return }
                    let image = await RemoteCardImage.image(for: url)
                    guard !Task.isCancelled else { return }
                    withAnimation(.smooth(duration: 0.32)) { remoteCard = image }
                }
                .toolbar {
                    if !editingCard {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("تم") { dismiss() }
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(!editingCard)
        .accessibilityHidden(editingCard)
        .interactiveDismissDisabled(editingCard)
        .environment(\.layoutDirection, .tamrin)
        .presentationDetents(editingCard ? [.large] : [.medium, .large], selection: $detent)
        .presentationDragIndicator(editingCard ? .hidden : .visible)
        // The card's own ground is a pale grey that fades to white at its
        // edges, so on a white sheet it had no outline at all. Two steps
        // down in light mode give it one; dark keeps the system sheet.
        .presentationBackground(Self.ground)
        .fullScreenCover(isPresented: $isRatingOnboardingOpen, onDismiss: beginRating) {
            RatingOnboardingSheet { isRatingOnboardingOpen = false }
        }
        .sheet(item: $draft) { session in
            if let submitRating {
                PlayerRatingSheet(
                    playerName: member.name,
                    draft: session,
                    submit: { try await submitRating($0) },
                    onFinish: { finishRating(with: $0) }
                )
            }
        }
    }

    /// The first rating I give a player others have rated is the moment the
    /// trade pays out, so it is shown paying out: the page comes back still
    /// locked, then the lock gives way to the numbers.
    ///
    /// The beat only ever delays the average. An edit had it open already and
    /// the first rating anyone gave him has no lock to open, so neither waits,
    /// and under Reduce Motion nothing does.
    private func finishRating(with summary: PlayerRatingSummary) {
        let opens = canSubmitRating && rating?.hasRated != true && rating?.isUnrated == false
        // Decided once, in a constant: whether the lock is ever released
        // must not hang on reading the state back in the call that set it.
        let holds = opens && !reduceMotion
        holdsLock = holds
        rating = summary
        draft = nil
        guard holds else { return }
        Task {
            // The half sheet leaves and the card springs back from its
            // close-up in about half a second; the lock opens once it is home.
            try? await Task.sleep(for: .seconds(0.7))
            withAnimation(.smooth(duration: 0.45)) { holdsLock = false }
            Haptics.impact(.light)
        }
    }

    private func openRating() {
        if RatingOnboarding.hasSeen {
            beginRating()
        } else {
            isRatingOnboardingOpen = true
        }
    }

    private func beginRating() {
        guard let ratingPosition, canSubmitRating else { return }
        let hasCard = cardPortrait != nil
        if hasCard { detent = .large }
        // The summary rides along for the outlier check at submit. It is as
        // old as this sheet, and missing if the fetch failed; the check is a
        // nudge, so stale is fine and missing just skips it.
        let session = PlayerRatingDraft(position: ratingPosition, initial: rating?.mine, hasCard: hasCard,
                                        crowd: rating)
        session.cardComesClose = cardComesClose
        draft = session
    }

    /// The width half of the close-up test in `ratingCard`: at its furthest
    /// in, does the card still run past both sides of a sheet this wide?
    ///
    /// The height half is left out on purpose. Height moves with the sheet's
    /// detent, which is still settling as the rating sheet comes up, and the
    /// rating sheet must not change its layout under the rater's thumb.
    private static func closeUpFits(width: CGFloat) -> Bool {
        2.35 >= width / 185 * 0.9
    }

    // MARK: - Details

    private func details(in viewport: CGSize) -> some View {
        VStack(spacing: 22) {
            if let portrait = cardPortrait {
                ratingCard(portrait, viewport: viewport)
            } else {
                identity
            }

            VStack(spacing: 22) {
                if canViewRating {
                    if cardPortrait != nil {
                        cardRatingActions
                    } else {
                        ratingPanel
                    }
                }

                additionalDetails
            }
            .opacity(editingCard ? 0 : 1)
            .animation(.easeOut(duration: 0.2), value: editingCard)
        }
    }

    private var additionalDetails: some View {
        VStack(spacing: 22) {
            facts

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(TamrinFont.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.blurReplace)
            }

            VStack(spacing: 10) {
                if onRemind != nil { reminderButton }
                if let onRemove { removeButton(onRemove) }
            }
        }
    }

    // MARK: - Identity

    private var identity: some View {
        VStack(spacing: 10) {
            PlayerPortrait(name: member.name, avatarData: avatarImageData, avatarUrl: member.avatarUrl)
            // Whose guest he is belongs with who he is, so it sits tight under
            // the name, the way it does on his row, and is read out with it,
            // rather than as one more row down among the facts.
            VStack(spacing: 4) {
                Text(member.name)
                    .font(TamrinFont.font(size: 24, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let registeredByLine {
                    Text(registeredByLine)
                        .font(TamrinFont.font(size: 14, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityElement(children: .combine)
            if !positionText.isEmpty {
                PositionTag(position: positionText)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The same artwork stays mounted as the ruler appears. Its unscaled
    /// frame remains in the scroll view, so closing restores the scroll position.
    private func ratingCard(_ portrait: UIImage, viewport: CGSize) -> some View {
        let session = editingCard ? draft : nil
        let hasAverage = rating?.isUnrated == false && rating?.average != nil && rating?.averageOverall != nil
        let locked = session == nil && hasAverage && !showsGroupRating
        // A locked card is its own way into the flow: the lock is the thing
        // people reach for. An open card stays inert, so an edit is never
        // started by a stray tap, and so does one with no position to weigh.
        let opensRating = locked && !holdsLock && canSubmitRating && ratingPosition != nil
        let width = min(360, max(1, viewport.width - 40))
        let size = PlayerCardView.designSize
        return GeometryReader { slot in
            let origin = slot.frame(in: .named("player-details-viewport")).minY
            // Reserve room for the system medium sheet and its top margin.
            // On the last step the rating sheet lowers to its result height
            // (`PlayerRatingSheet.resultHeight`), and the finished card grows
            // into the room it gave up.
            let onResult = session != nil && session?.attribute == nil
            let visibleHeight = onResult
                ? max(1, viewport.height - PlayerRatingSheet.resultHeight - 12)
                : max(1, viewport.height * 0.43)
            let focus = reduceMotion ? nil : session?.attribute
            let target = focus.flatMap { PlayerCardView.center(of: $0) }
                ?? CGPoint(x: size.width / 2, y: size.height / 2)
            let fit = width / size.width
            let overview = min(fit, (max(1, visibleHeight - 16)) / size.height)
            let zoom = min(2.35, viewport.width / 185, visibleHeight / 120)
            // A close-up only reads as one while the card still runs past both
            // sides of the sheet. A wide sheet (iPhone Duo open) would show
            // the card's own edge in mid-air, so it keeps the whole card.
            // On a phone the width is what limits the zoom, so it always fills.
            let fillsWidth = focus != nil && zoom >= viewport.width / 185 * 0.9
            let scale = session == nil ? fit : (fillsWidth ? zoom : overview)
            // Let the card occupy the space vacated by the Done button,
            // leaving clearance above the sheet's drag indicator on small phones.
            let centerY = session == nil ? slot.size.height / 2 : visibleHeight / 2 - origin - 32
            PlayerCardView(
                name: member.name, position: positionText,
                overall: session?.overall ?? rating?.averageOverall ?? LineupStrength.neutral,
                scores: session?.scores ?? rating?.average ?? .neutral,
                portrait: Image(uiImage: portrait),
                showsScores: session != nil || hasAverage,
                locksScores: locked,
                change: session == nil && hasAverage && !locked ? rating?.change : nil,
                draft: session
            )
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale)
            .position(x: slot.size.width / 2 + (fillsWidth ? (size.width / 2 - target.x) * scale : 0),
                      y: centerY + (fillsWidth ? (size.height / 2 - target.y) * scale : 0))
            .animation(reduceMotion ? nil : .smooth(duration: 0.54, extraBounce: 0.04), value: session?.stepIndex)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: width, height: width / PlayerCardView.aspectRatio)
        // One gesture switched on and off, not a branch: wrapping the card
        // only while it is locked would give it a new identity when the flow
        // opens, and the zoom onto the first attribute would be lost. The
        // labelled button under the card is VoiceOver's way in.
        .contentShape(.rect(cornerRadius: PlayerCardView.cornerRadius * width / size.width,
                            style: .continuous))
        .gesture(TapGesture().onEnded {
            // The card has no pressed state to show, so the tap is felt.
            Haptics.impact(.light)
            openRating()
        }, isEnabled: opensRating)
    }

    /// Under the card: who rated him first, then the way to rate him. The
    /// count sits against the card it describes, and the button under it says
    /// what tapping buys.
    @ViewBuilder
    private var cardRatingActions: some View {
        let status = ratingStatus
        VStack(spacing: 12) {
            RatingStatusRow(status: status)

            if canSubmitRating, ratingPosition != nil {
                Button(action: openRating) {
                    Label(status.actionTitle, systemImage: status.actionSymbol)
                        .frame(maxWidth: .infinity)
                }
                .tamrinPrimaryAction(tint: playerRatingActionTint)
                .disabled(status.phase == .loading)
            }
        }
    }

    // MARK: - Rating

    /// Whether this person has earned the right to see the number.
    ///
    /// Rating is a trade, not a lookup: you get the group's verdict once you
    /// have given yours. Showing it first lets someone read the room and then
    /// rate to match it, which quietly turns an average of independent opinions
    /// into an average of one opinion repeated.
    ///
    /// Anyone who cannot rate at all is not being asked for anything, so
    /// nothing is withheld from them — a player's own sheet still shows him
    /// what the group thinks.
    ///
    /// One thing does reach a rater before he submits, on purpose: when his
    /// Overall lands far from the others', the flow asks him once whether he
    /// means it (`RatingOutlier`). That tells him which side of the group he
    /// is on and nothing more, once per attempt, and only when enough people
    /// have rated the player that the side gives no one's number away.
    private var revealsRating: Bool {
        guard canSubmitRating else { return true }
        return rating?.hasRated == true
    }

    /// `revealsRating`, less the beat it is held closed after a first rating.
    private var showsGroupRating: Bool { revealsRating && !holdsLock }

    /// The words for the state the rating is in, read once for the row, the
    /// panel and the button.
    private var ratingStatus: PlayerRatingStatus {
        PlayerRatingStatus(
            rating: rating,
            isLoading: isLoadingRating && rating == nil,
            loadFailed: ratingLoadFailed,
            canSubmit: canSubmitRating,
            positionRequired: canSubmitRating && ratingPosition == nil,
            reveals: showsGroupRating
        )
    }

    @ViewBuilder
    private var ratingPanel: some View {
        let onRate: (() -> Void)? = canSubmitRating && ratingPosition != nil ? { openRating() } : nil
        if showsGroupRating, let rating, let average = rating.average,
           let overall = rating.averageOverall {
            RatedPanel(
                sport: ratingSport,
                average: average,
                overall: overall,
                status: ratingStatus,
                change: rating.change,
                onAction: onRate
            )
            .transition(.blurReplace)
        } else {
            // No change arrow while it is closed: the arrow alone says which
            // way the hidden average last moved.
            LockedRatingPanel(status: ratingStatus, onRate: onRate)
                .transition(.blurReplace)
        }
    }

    // MARK: - Facts

    /// Two square tiles over one wide row: the shape the group already reads on
    /// the team page, so the player's numbers are not a second visual language.
    private var facts: some View {
        VStack(spacing: 10) {
            if showsPayment {
                HStack(spacing: 10) {
                    FactTile(
                        symbol: "banknote.fill",
                        value: share == 0 ? String(localized: "مجاني") : String(localized: "\(share.cleanAmount) ﷼"),
                        caption: String(localized: "قطته")
                    )
                    FactTile(
                        symbol: paymentTile.symbol,
                        value: paymentTile.value,
                        caption: paymentTile.caption,
                        tint: paymentTile.tint
                    )
                }
            }

            if let seatNumber {
                FactRow(
                    symbol: "flag.checkered",
                    caption: String(localized: "ترتيبه في التسجيل"),
                    value: seatNumber.arabicOrdinal
                )
            }

            if let joinedAt = member.joinedAt {
                FactRow(
                    symbol: "clock.badge.checkmark",
                    caption: String(localized: "سجّل يوم"),
                    value: "\(joinedAt.arabicDate) · \(joinedAt.arabicTime)"
                )
            }
        }
    }

    // MARK: - Actions

    /// Three states in one control: ready, just-sent, and counting down. The
    /// just-sent state is deliberately loud — a filled green bar with a
    /// checkmark — because the push itself leaves no trace on this screen.
    private var reminderButton: some View {
        Button {
            Task { await sendReminder() }
        } label: {
            HStack(spacing: 9) {
                if isSending {
                    ProgressView().controlSize(.small).tint(TamrinTheme.ink)
                } else {
                    Image(systemName: justSent ? "checkmark.circle.fill" : "bell.badge.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }

                Text(reminderTitle)
                    .font(TamrinFont.font(size: 16, weight: .bold))
                    .contentTransition(.numericText())
            }
            .foregroundStyle(justSent ? .white : (isCoolingDown ? Color.secondary : .white))
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(reminderBackground, in: .rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(SpringCardPressStyle())
        .disabled(isSending || isCoolingDown)
        .accessibilityLabel(reminderTitle)
        .accessibilityHint(
            isCoolingDown
                ? String(localized: "أُرسل تذكير قريبًا. الزر يفتح بعد \(remainingText)")
                : String(localized: "يرسل إشعارًا للاعب يذكّره بدفع قطته")
        )
    }

    private var reminderTitle: String {
        if justSent && !isCoolingDown { return String(localized: "أُرسل التذكير") }
        if justSent { return String(localized: "أُرسل التذكير · \(remainingText)") }
        if isCoolingDown { return String(localized: "تقدر تذكّره بعد \(remainingText)") }
        return String(localized: "تذكير بالقطة")
    }

    private var reminderBackground: Color {
        if justSent { return TamrinTheme.brandGreen }
        if isCoolingDown { return TamrinTheme.secondary }
        return TamrinTheme.success
    }

    private func removeButton(_ remove: @escaping () -> Void) -> some View {
        Button(role: .destructive) {
            dismiss()
            remove()
        } label: {
            Label(removeTitle, systemImage: "person.badge.minus")
                .font(TamrinFont.font(size: 15, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.red)
        .background(.red.opacity(0.12), in: .rect(cornerRadius: 22, style: .continuous))
    }

    /// Swaps the content inside the fixed half-sheet and holds taps off until
    /// the replacement animation has settled.
    @MainActor
    private func fetchRating() async {
        guard let loadRating, rating == nil else { return }
        isLoadingRating = true
        defer { isLoadingRating = false }
        do {
            rating = try await loadRating()
            ratingLoadFailed = false
        } catch {
            ratingLoadFailed = true
            // Deliberately silent: a rating that will not load is not worth an
            // alert over a sheet whose real subject is the player. The panel
            // keeps its locked state and the button still opens the flow,
            // which reports its own failure if the write fails too.
        }
    }

    @MainActor
    private func sendReminder() async {
        guard let onRemind, !isSending, !isCoolingDown else { return }
        isSending = true
        errorMessage = nil

        let outcome = await onRemind()
        isSending = false

        switch outcome {
        case .sent(let nextAllowedAt):
            Haptics.success()
            now = Date()
            cooldownEndsAt = nextAllowedAt
            justSent = true
        case .tooSoon(let nextAllowedAt):
            Haptics.impact(.rigid)
            now = Date()
            cooldownEndsAt = nextAllowedAt
            errorMessage = String(localized: "أُرسل تذكير لهذا اللاعب قبل قليل.")
        case .failure(let message):
            Haptics.error()
            errorMessage = message
        }
    }
}

// MARK: - Rating panels

/// The group's anonymous Overall in a crest, the six averages beneath, and a
/// quiet way back into the caller's own rating flow when editing is allowed.
private struct RatedPanel: View {
    let sport: RatingSport
    let average: PlayerRatingScores
    let overall: Int
    /// Who rated him, his band and my own Overall, in the same words the row
    /// under a card uses.
    let status: PlayerRatingStatus
    var change: PlayerRatingChange?
    var onAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                VStack(spacing: 0) {
                    RatingCrest(value: overall)
                    if let change { RatingChangeIndicator(change: change, compact: true) }
                }

                RatingStatusText(status: status)

                Spacer(minLength: 0)
            }

            AttributeGrid(scores: average, sport: sport)

            if let onAction {
                Button(action: onAction) {
                    Label(status.actionTitle, systemImage: status.actionSymbol)
                        .frame(maxWidth: .infinity)
                }
                .tamrinSecondaryAction()
            }
        }
        .padding(16)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

/// The panel before the group's numbers can be shown: still loading, nobody
/// has rated him, or closed until I do. What it says comes from
/// `PlayerRatingStatus`.
///
/// Its button is the flow's own blue, as it is under a card. The button used
/// to be a quiet grey so it would not outshout the player, and that made the
/// one thing there is to do here the easiest thing to miss.
private struct LockedRatingPanel: View {
    let status: PlayerRatingStatus
    var onRate: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                RatingCrest(value: nil)

                RatingStatusText(status: status)

                Spacer(minLength: 0)
            }

            if let onRate {
                Button(action: onRate) {
                    Label(status.actionTitle, systemImage: status.actionSymbol)
                        .frame(maxWidth: .infinity)
                }
                .tamrinPrimaryAction(tint: playerRatingActionTint)
                .disabled(status.phase == .loading)
            }
        }
        .padding(16)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

/// The Overall as a card crest: one number, sized to be read across a room,
/// on the band colour that says roughly where it sits.
struct RatingCrest: View {
    /// Nil draws the locked crest.
    let value: Int?
    var size: CGFloat = 74

    private var band: RatingBand? { value.map { RatingBand($0) } }
    private var tint: Color { band?.color ?? TamrinTheme.secondary }
    /// Each band says which of ink and white reads on it.
    private var lettering: Color { band?.onColor ?? TamrinTheme.ink }

    var body: some View {
        VStack(spacing: 0) {
            if let value {
                Text(value.tamrinNumber)
                    .font(TamrinFont.font(size: size * 0.42, weight: .bold))
                    .foregroundStyle(lettering)
                    .contentTransition(.numericText())
                Text("الإجمالي")
                    .font(TamrinFont.font(size: size * 0.145, weight: .medium))
                    .foregroundStyle(lettering.opacity(0.7))
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.3, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(
                    // A crest, not a flat chip: the light falls from the top
                    // the way it does on the exercise posters.
                    LinearGradient(
                        colors: [tint, tint.opacity(value == nil ? 1 : 0.72)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { String(localized: "التقييم الإجمالي \($0)") } ?? String(localized: "التقييم مقفل"))
    }
}

/// The six attributes as two columns of short bars — a shape that survives
/// being 150pt wide, which a radar chart does not.
struct AttributeGrid: View {
    let scores: PlayerRatingScores
    var sport: RatingSport = .football
    /// Passed by the rating flow's summary, where every bar is a way back to
    /// the step that set it. Nil elsewhere: the panel is a readout, not a
    /// control.
    var onSelect: ((PlayerAttribute) -> Void)?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 7) {
            ForEach(sport.attributes) { attribute in
                if let onSelect {
                    Button { onSelect(attribute) } label: {
                        AttributeBar(
                            attribute: attribute,
                            value: scores[attribute],
                            isEditable: true
                        )
                    }
                    .buttonStyle(SpringCardPressStyle())
                    .accessibilityHint("يرجعك لتعديل \(attribute.title)")
                } else {
                    AttributeBar(attribute: attribute, value: scores[attribute])
                }
            }
        }
    }
}

private struct AttributeBar: View {
    let attribute: PlayerAttribute
    let value: Int
    /// Draws the pencil that says this bar is a way back into the flow.
    var isEditable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(attribute.shortTitle)
                    .font(TamrinFont.font(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                if isEditable {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Text(value.tamrinNumber)
                    .font(TamrinFont.font(size: 13, weight: .bold))
                    .contentTransition(.numericText())
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(RatingBand(value).color)
                        .frame(width: max(geo.size.width * CGFloat(value) / 100, 3))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            // A way back into the flow wears the flow's own blue. It used to
            // be a green wash, which was fine under green bars and muddies a
            // scale that now runs from red to violet.
            isEditable ? playerRatingActionTint.opacity(0.10) : Color.primary.opacity(0.04),
            in: .rect(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(attribute.title): \(value)")
    }
}

// MARK: - Position

/// The player's position: the word, on the colour that identifies it. The
/// colour is the whole design — a drawn pitch said the same thing in far more
/// space, and this sheet has none to spare.
struct PositionTag: View {
    let position: String

    private var tint: Color { PlayerPosition.resolved(from: position).tint }

    /// `position` is the stored (Arabic) value; the tag shows it in the app
    /// language.
    private var title: String { PlayerPosition.exact(from: position)?.title ?? position }

    var body: some View {
        Text(title)
            .font(TamrinFont.font(size: 13, weight: .bold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: .capsule)
            .accessibilityLabel("مركزه: \(title)")
    }
}

// MARK: - Building blocks

/// The player's photo at the size the sheet opens on, on the same avatar the
/// roster rows draw so a photo added anywhere shows here too.
private struct PlayerPortrait: View {
    let name: String
    var avatarData: Data?
    let avatarUrl: String?

    var body: some View {
        MemberAvatar(
            name: name,
            size: 104,
            imageData: avatarData,
            imageUrl: avatarUrl,
            tint: TamrinTheme.secondary,
            foreground: .primary
        )
        .overlay {
            Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }
}

/// One square fact: a symbol, the figure, and what the figure is.
private struct FactTile: View {
    let symbol: String
    let value: String
    let caption: String
    var tint: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(TamrinFont.font(size: 17, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(TamrinFont.font(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .padding(14)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(caption): \(value)")
    }
}

/// One wide fact, for the values a square would have to shrink.
private struct FactRow: View {
    let symbol: String
    let caption: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(TamrinTheme.secondary, in: .circle)

            Text(caption)
                .font(TamrinFont.font(size: 14, weight: .regular))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Text(value)
                .font(TamrinFont.font(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(caption): \(value)")
    }
}

extension Int {
    /// «الثالث» rather than «#3»: the roster position reads as a sentence, and
    /// past tenth it falls back to the numeral, which is how it is said aloud.
    var arabicOrdinal: String {
        guard self >= 1 else { return "—" }
        // English has a real ordinal form («3rd»), so it needs no word list.
        guard AppLanguage.isArabic else {
            let formatter = NumberFormatter()
            formatter.numberStyle = .ordinal
            formatter.locale = .tamrin
            return formatter.string(from: NSNumber(value: self)) ?? "\(self)"
        }
        let names = [
            "الأول", "الثاني", "الثالث", "الرابع", "الخامس",
            "السادس", "السابع", "الثامن", "التاسع", "العاشر"
        ]
        if self <= names.count { return names[self - 1] }
        return "رقم \(formatted(.number.locale(.tamrin).grouping(.never)))"
    }

    /// The app's digits (0 to 9 in both languages), ungrouped: every rating
    /// figure in the app.
    var tamrinNumber: String {
        formatted(.number.locale(.tamrin).grouping(.never))
    }
}

#Preview {
    Color.black
        .sheet(isPresented: .constant(true)) {
            PlayerDetailsSheet(
                member: FeedMember(
                    id: UUID(),
                    name: "أبو صقر",
                    status: .paymentPending,
                    userId: UUID(),
                    isManual: false,
                    joinedAt: .now,
                    position: "وسط"
                ),
                share: 312.5,
                seatNumber: 3,
                showsPayment: true,
                onRemind: { .sent(nextAllowedAt: Date().addingTimeInterval(3600)) },
                onRemove: {}
            )
        }
}
