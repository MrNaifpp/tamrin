import SwiftUI
import Combine

/// What a finished session's page knows of its award.
///
/// The page asks for it, not the row. A row with nothing to draw is not on the
/// page, so none of its tasks run: from two days after a match, when it no
/// longer shows while it loads, nobody asked who had won and he was gone.
@MainActor @Observable
final class MatchAwardEntry {
    let eventID: UUID
    private(set) var award: MatchAward?
    /// The reveal has been watched on this phone, so his name is no secret.
    private(set) var isWatched: Bool

    init(eventID: UUID) {
        self.eventID = eventID
        award = MatchAwardService.shared.known(eventID)
        isWatched = MatchAwardReveal.isWatched(eventID)
    }

    /// For the server's 48 hours after a match the row is up at once, before
    /// the award has loaded. After them it comes with its winner.
    func isShown(endedAt: Date) -> Bool {
        if let award { return award.status != .unavailable }
        #if DEBUG
        // The trial's session with shares still owed has no award to load.
        if eventID == HomeDebugMemberFixture.paymentReviewPastEventID { return false }
        #endif
        let now = Date.now
        return endedAt <= now && now < endedAt.addingTimeInterval(48 * 3600)
    }

    /// Asked again when no answer comes: nothing on an old session's page says
    /// that its winner is missing.
    func load(endedAt: Date) async {
        for wait in [0, 2, 5, 10, 20] {
            if wait > 0 { do { try await Task.sleep(for: .seconds(wait)) } catch { return } }
            if await reload(endedAt: endedAt) { return }
        }
    }

    /// False when no answer came. What is already on the page then stays.
    @discardableResult
    func reload(endedAt: Date) async -> Bool {
        isWatched = MatchAwardReveal.isWatched(eventID)
        guard let answer = try? await MatchAwardService.shared.get(eventID) else { return false }
        // A row that was not there makes its room, and what is under it moves
        // down with it.
        let arrives = !isShown(endedAt: endedAt) && answer.status != .unavailable
        withAnimation(arrives && !UIAccessibility.isReduceMotionEnabled ? .smooth(duration: 0.35) : nil) {
            award = answer
        }
        return true
    }
}

private struct MatchAwardWatch: ViewModifier {
    let entry: MatchAwardEntry
    let endedAt: Date?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: endedAt) {
                guard let endedAt else { return }
                await entry.load(endedAt: endedAt)
            }
            .onReceive(NotificationCenter.default.publisher(for: .matchAwardDemoChanged)) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .eventPushReceived)) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .matchAwardNomineeFinished)) { _ in reload() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reload() }
            }
    }

    private func reload() {
        guard let endedAt else { return }
        Task { await entry.reload(endedAt: endedAt) }
    }
}

extension View {
    /// For an exercise page: reads its award when the page opens and whenever
    /// it may have moved on. `endedAt` is nil for a session that has none.
    func watchesMatchAward(_ entry: MatchAwardEntry, endedAt: Date?) -> some View {
        modifier(MatchAwardWatch(entry: entry, endedAt: endedAt))
    }
}

/// The award on a finished session's page. Draws nothing where there is none.
struct MatchAwardEntryView: View {
    let entry: MatchAwardEntry
    let artName: String
    let endedAt: Date
    /// The session's group. The winner's numbers are read from it.
    let workspaceID: UUID?
    /// Who was on the list that day, for the winner's picture as it is now.
    /// The award keeps the one he had when he was named.
    let roster: [FeedMember]
    @State private var presented = false

    private var award: MatchAward? { entry.award }

    var body: some View {
        if entry.isShown(endedAt: endedAt) {
            Button { open() } label: { hero }
                .buttonStyle(.plain)
                // Once the page has made room: sooner, and his name is read
                // through the row that is still moving out of its place.
                .transition(.opacity.animation(.easeOut(duration: 0.22).delay(0.14)))
                .fullScreenCover(isPresented: $presented,
                                 onDismiss: { Task { await entry.reload(endedAt: endedAt) } }) {
                    MatchAwardFlowView(eventID: entry.eventID, artName: artName, workspaceID: workspaceID)
                        .overPageGround()
                }
        }
    }

    // MARK: - The container

    /// The biggest thing on the page while the award is running, made of
    /// the page's own pieces: the glass card the status panel uses, white
    /// type, and the soft capsule the page's secondary buttons wear. What sets
    /// it apart is size and a stated next step, never a colour of its own.
    private var hero: some View {
        let copy = award.map(heroCopy) ?? HeroCopy(title: String(localized: "رجل المباراة"),
                                                    detail: String(localized: "جارٍ التحميل…"),
                                                    action: nil)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                if let winner = copy.winner {
                    MemberAvatar(name: winner.name, size: 52, imageUrl: picture(of: winner))
                } else {
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.13), in: .circle)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        // His face has the cup's place, so the cup stands by its name.
                        if copy.winner != nil {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text("رجل المباراة")
                            .font(TamrinFont.font(size: 13, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.62))
                    Text(copy.title)
                        .font(TamrinFont.font(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        // A name is what the row is for, so a long one is
                        // never cut.
                        .lineLimit(copy.winner == nil ? 1 : 2)
                        .minimumScaleFactor(0.8)
                    Text(copy.detail)
                        .font(TamrinFont.font(size: 13, weight: .regular))
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                if copy.action == nil {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }

            if let action = copy.action {
                // The page's glass button with four more points above and below
                // the word: it is the one next step on the biggest card here.
                Text(action)
                    .font(TamrinFont.font(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: TamrinControlMetrics.glassActionHeight + 8)
                    .background(.white.opacity(0.13), in: .capsule)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .tamrinGlassCard()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private struct HeroCopy {
        let title: String
        let detail: String
        /// The button, only when there is something for him to do now.
        let action: String?
        /// Who won, once the row may say so. His face stands for the cup.
        var winner: MatchAwardPlayer? = nil
    }

    private func heroCopy(_ award: MatchAward) -> HeroCopy {
        // The vote waits for him, organizer or not: that comes before all.
        if award.todo != nil {
            return HeroCopy(title: String(localized: "أنت مرشّح لرجل المباراة"),
                            detail: String(localized: "كمّل بياناتك عشان ينزل التصويت."),
                            action: String(localized: "كمّلها الحين"))
        }
        if award.waiting != nil {
            return HeroCopy(title: String(localized: "ننتظر المرشحين"),
                            detail: award.players.missingDetails.map { String(localized: "باقي \($0)، وبعدها ينزل التصويت.") }
                                ?? String(localized: "ينزل التصويت خلال لحظات"),
                            action: nil)
        }
        // He has done his part, and the other two have not.
        if award.isNominated == true {
            return HeroCopy(title: String(localized: "أنت مرشّح لرجل المباراة"),
                            detail: String(localized: "ينزل التصويت أول ما يكمّل بقية المرشحين."),
                            action: nil)
        }
        switch award.status {
        case .nomination where award.canNominate:
            return HeroCopy(title: String(localized: "رشّح ثلاثة لاعبين"),
                            detail: String(localized: "والفريق يصوّت على واحد منهم."),
                            action: String(localized: "رشّح الحين"))
        case .nomination, .unavailable:
            return HeroCopy(title: String(localized: "الترشيحات عند المشرف"),
                            detail: String(localized: "يوصلك تنبيه أول ما يبدأ التصويت."),
                            action: nil)
        case .open where award.myVoteId == nil:
            return HeroCopy(title: String(localized: "مين صنع الفارق اليوم؟"),
                            detail: String(localized: "صوّت لرجل المباراة. التصويت سرّي."),
                            action: String(localized: "صوّت الحين"))
        case .open:
            return HeroCopy(title: String(localized: "وصل صوتك"),
                            detail: String(localized: "النتيجة تطلع أول ما يخلص التصويت."),
                            action: nil)
        case .announcing:
            return HeroCopy(title: String(localized: "نعلن النتيجة…"),
                            detail: String(localized: "رجل المباراة بعد لحظات."),
                            action: String(localized: "شوف"))
        case .closed:
            guard let winner = award.winner else {
                return HeroCopy(title: String(localized: "انتهى التصويت"),
                                detail: String(localized: "لم تُسجّل أصوات هذه المرة."),
                                action: nil)
            }
            // Three days of surprise for whoever has not watched it. After
            // them, and for good, the session says who won it.
            guard award.isHistory || entry.isWatched else {
                return HeroCopy(title: String(localized: "طلع رجل المباراة"),
                                detail: String(localized: "شوف من اختاره الفريق."),
                                action: String(localized: "شوف النتيجة"))
            }
            return HeroCopy(title: winner.name,
                            detail: String(localized: "باختيار الفريق"),
                            action: nil,
                            winner: winner)
        }
    }

    /// The award's page, or for a nominee with something to finish the flow
    /// that takes him through it.
    private func open() {
        guard award?.todo != nil, award?.waiting == nil else { presented = true; return }
        Task { await MatchAwardNominee.shared.look(invited: true) }
    }

    private func picture(of winner: MatchAwardPlayer) -> String? {
        guard let listed = roster.first(where: { $0.id == winner.id }) else { return winner.avatarURL }
        return listed.avatarUrl
    }
}
