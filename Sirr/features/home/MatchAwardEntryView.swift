import SwiftUI
import Combine

/// Lives between the registered-player count and the lineup. It never reserves
/// space on Home or adds an unrelated floating call to action.
struct MatchAwardEntryView<Fallback: View>: View {
    let eventID: UUID
    var artName: String
    /// When the match ended. Inside the server's 48-hour window the card shows
    /// at once, before the award has loaded, instead of popping in later.
    var endedAt: Date? = nil
    private let fallback: Fallback
    @State private var award: MatchAward?
    @State private var presented = false
    @Environment(\.scenePhase) private var scenePhase

    init(eventID: UUID, artName: String, endedAt: Date? = nil, @ViewBuilder fallback: () -> Fallback) {
        self.eventID = eventID
        self.artName = artName
        self.endedAt = endedAt
        self.fallback = fallback()
        #if DEBUG
        if eventID == HomeDebugMemberFixture.matchAwardEventID {
            _award = State(initialValue: MatchAwardModel.scenarioModel.award)
        }
        #endif
    }

    var body: some View {
        Group {
            if award.map({ $0.status != .unavailable }) ?? isInWindow {
                Button { open() } label: { hero }
                    .buttonStyle(.plain)
            } else {
                fallback
            }
        }
        .task(id: eventID) { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .matchAwardDemoChanged)) { _ in
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .eventPushReceived)) { _ in
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .matchAwardNomineeFinished)) { _ in
            Task { await reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .fullScreenCover(isPresented: $presented, onDismiss: { Task { await reload() } }) {
            MatchAwardFlowView(eventID: eventID, artName: artName)
                .overPageGround()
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
                Image(systemName: "trophy.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.13), in: .circle)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("رجل المباراة")
                        .font(TamrinFont.font(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                    Text(copy.title)
                        .font(TamrinFont.font(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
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
            return HeroCopy(title: String(localized: "طلع رجل المباراة"),
                            detail: String(localized: "شوف من اختاره الفريق."),
                            action: String(localized: "شوف النتيجة"))
        }
    }

    /// The award's page, or for a nominee with something to finish the flow
    /// that takes him through it.
    private func open() {
        guard award?.todo != nil, award?.waiting == nil else { presented = true; return }
        Task { await MatchAwardNominee.shared.look(invited: true) }
    }

    /// Mirrors the server's window: from the end of the match for 48 hours.
    private var isInWindow: Bool {
        #if DEBUG
        // The trial's session with shares still owed has no award to load.
        if eventID == HomeDebugMemberFixture.paymentReviewPastEventID { return false }
        #endif
        guard let endedAt else { return false }
        let now = Date.now
        return endedAt <= now && now < endedAt.addingTimeInterval(48 * 3600)
    }

    private func reload() async {
        do { award = try await MatchAwardService.shared.get(eventID) }
        catch { /* Preserve an already loaded action during a connection failure. */ }
    }
}
