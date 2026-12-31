import SwiftUI

/// What a nominee goes through before the vote he is in can go out: his card,
/// then where he is from.
///
/// It is one flow and not two errands. Finishing the card does not send him
/// back to a profile he never opened: the next step takes its place, in the
/// same cover and on the same ground, and the end of it is the vote he let go.
/// Only what he is missing is asked for. While others wait for him there is no
/// way out but through, unless a step cannot be done.
struct MatchAwardNomineeFlow: View {
    let feed: HomeStore
    let nominee: MatchAwardNominee

    private enum Step { case card, place }
    private enum Page: Equatable { case opening, step(Step), done(NomineeEnding), vote }

    /// As it stood when the flow came up. Finishing the first of two steps
    /// must not turn the second into the first of one.
    private let opened: MatchAwardTodo
    private let steps: [Step]
    /// Steps he finished before the app was closed on him. They still count.
    private let stepsBehind: Int
    @State private var page: Page
    @State private var summary: PlayerRatingSummary?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(feed: HomeStore, nominee: MatchAwardNominee, todo: MatchAwardTodo) {
        self.feed = feed
        self.nominee = nominee
        opened = todo
        let steps = (todo.needsCard ? [Step.card] : []) + (todo.needsPlace ? [.place] : [])
        self.steps = steps
        let begun = MatchAwardNominee.stepsBegun(todo.eventId)
        stepsBehind = max(0, begun - steps.count)
        _page = State(initialValue: begun > 0 ? steps.first.map(Page.step) ?? .opening : .opening)
    }

    /// The server's latest word on it.
    private var todo: MatchAwardTodo { nominee.todo ?? opened }

    var body: some View {
        ZStack {
            switch page {
            case .opening:
                NomineeOpeningPage(todo: todo, isReleased: nominee.isReleased, card: card,
                                   begin: begin, leave: nominee.leave)
                    .verticalBarHost()
                    .transition(.opacity)
            case .step(.card):
                PlayerCardPage(feed: feed, sport: sport, step: flowStep(.card))
                    .verticalBarHost()
                    .transition(.opacity)
            case .step(.place):
                NomineePlacePage(step: flowStep(.place), kept: feed.hometown, save: nominee.savePlace)
                    .verticalBarHost()
                    .transition(.opacity)
            case .done(let ending):
                NomineeDonePage(ending: ending, card: card, place: feed.hometown?.name,
                                check: { await end() }, vote: vote, close: nominee.leave)
                    .verticalBarHost()
                    .transition(.opacity)
            case .vote:
                // Closing it closes the cover it stands in.
                MatchAwardFlowView(eventID: opened.eventId)
                    .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.scenePhase, nominee.scenePhase)
        // The app stays under it, blurred, as it does under the announcements.
        .overPageGround()
        .task { summary = try? await feed.myPlayerRating(in: sport) }
        .task(id: todo.opensAt) { await watchForTheVote() }
        .onChange(of: nominee.isMoot) { _, moot in
            // In the middle of a step he is left to finish what he started.
            if moot, page == .opening { nominee.leave() }
        }
    }

    // MARK: Moving through it

    private func begin() {
        MatchAwardNominee.markBegun(opened.eventId, steps: steps.count)
        guard let first = steps.first else { return }
        Haptics.impact(.light)
        go(to: .step(first))
    }

    private func flowStep(_ step: Step) -> FlowStep {
        FlowStep(number: stepsBehind + (steps.firstIndex(of: step) ?? 0) + 1, count: stepsBehind + steps.count,
                 isOptional: nominee.isReleased || nominee.isMoot, leave: nominee.leave) {
            guard let index = steps.firstIndex(of: step) else { return }
            // He has just been through what the announcement is about.
            if step == .card { PlayerCardAnnouncement.markSeen() }
            if index + 1 < steps.count { go(to: .step(steps[index + 1])) } else { await end() }
        }
    }

    /// The last thing was saved. What became of the vote is for the server to
    /// say: it may be out, or still waiting for one of the others.
    private func end() async {
        let ending: NomineeEnding
        if let award = try? await MatchAwardService.shared.get(opened.eventId) {
            ending = switch award.status {
            case .open: .voting(canVote: award.canVote)
            case .nomination: award.todo == nil ? .waiting : .unfinished
            default: .saved
            }
        } else {
            ending = .saved
        }
        if page != .done(ending) { go(to: .done(ending)) }
    }

    private func vote() {
        if nominee.awardOnScreen == opened.eventId { nominee.leave() } else { go(to: .vote) }
    }

    private func go(to next: Page) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) { page = next }
    }

    /// The server opens the vote within a minute of the time it gave, whether
    /// he is done or not. From then on he may leave.
    private func watchForTheVote() async {
        let wait = todo.opensAt.timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        while !Task.isCancelled, !nominee.isReleased, !nominee.isMoot {
            await nominee.look()
            try? await Task.sleep(for: .seconds(10))
        }
    }

    // MARK: His card

    /// The sport the match was played in, whichever group is open in Home.
    private var sport: RatingSport? {
        feed.occurrence(withID: opened.eventId).flatMap(feed.team(for:)).flatMap { RatingSport(sport: $0.sport) }
    }

    private var card: NomineeCard {
        let shown = sport ?? feed.currentRatingSport
        let rated = summary?.position ?? ""
        return NomineeCard(name: feed.profileName.isEmpty ? String(localized: "لاعب") : feed.profileName,
                           position: rated.isEmpty ? feed.position(in: shown) ?? "" : rated,
                           overall: summary?.averageOverall ?? LineupStrength.neutral,
                           scores: summary?.average ?? .neutral, change: summary?.change, sport: shown,
                           portrait: PlayerCardLibrary.shared.portrait(for: feed.currentUserID))
    }
}

/// His card as it is now, for the pages on either side of the steps.
private struct NomineeCard {
    var name: String
    var position: String
    var overall: Int
    var scores: PlayerRatingScores
    var change: PlayerRatingChange?
    var sport: RatingSport
    var portrait: UIImage?

    var image: Image? { portrait.map { Image(uiImage: $0) } }
}

/// How it ended, from what the server says once his last step is saved.
enum NomineeEnding: Equatable {
    /// He was the last one, and the vote is out.
    case voting(canVote: Bool)
    /// One of the others is still at it.
    case waiting
    /// He went past a step that could not be done.
    case unfinished
    case saved
}

/// The words over the picture, as the announcements set them, so the flow
/// reads as the app talking and not as a form.
private struct NomineeHeading: View {
    var over: String?
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            if let over {
                Text(over)
                    .font(TamrinFont.font(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Text(title)
                .font(TamrinFont.font(size: 27, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(TamrinFont.font(size: 16, weight: .regular))
                .foregroundStyle(.white.opacity(0.66))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
    }
}

/// Words over a picture over a button: the page every part of the flow that is
/// not the card's own is built on. The button stands exactly where the card
/// page has its own, so «سوّ بطاقتك» becomes «اختر صورة» without moving.
private struct NomineePage<Words: View, Art: View, Under: View>: View {
    var leave: (() -> Void)?
    let action: String
    var isBusy = false
    let perform: () -> Void
    @ViewBuilder let words: () -> Words
    @ViewBuilder let art: (CGSize) -> Art
    /// The line under the button.
    @ViewBuilder let under: () -> Under

    @Environment(\.hasVerticalBar) private var hasVerticalBar

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                words()
                Spacer(minLength: 0)
                let band = CGSize(width: proxy.size.width, height: proxy.size.height * 0.62)
                art(band).frame(width: band.width, height: band.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Spacer()
                if let leave, !hasVerticalBar { FlowLaterButton(action: leave) }
            }
            .frame(height: 44)
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        }
        .toolbar {
            if let leave, hasVerticalBar {
                ToolbarItem(placement: .cancellationAction) { Button("بعدين", action: leave) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                TamrinActionButton(title: action, isLoading: isBusy, tint: .white, labelColor: .black, action: perform)
                under()
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
    }
}

// MARK: - Opening

/// Why he is here, what is left, and how long he has. The card under it is his
/// own, writing itself, with only the photo missing: the thing the first step
/// asks for.
private struct NomineeOpeningPage: View {
    let todo: MatchAwardTodo
    let isReleased: Bool
    let card: NomineeCard
    let begin: () -> Void
    let leave: () -> Void

    var body: some View {
        NomineePage(leave: isReleased ? leave : nil,
                    action: todo.needsCard ? String(localized: "سوّ بطاقتك") : String(localized: "حدّد منطقتك"),
                    perform: begin) {
            NomineeHeading(over: todo.title, title: String(localized: "أنت مرشّح لرجل المباراة 🏆"), detail: detail)
        } art: { band in
            let width = min(260, (band.height - 28) * PlayerCardView.aspectRatio)
            PlayerCardAssembly(size: CGSize(width: width, height: width / PlayerCardView.aspectRatio),
                               name: card.name, position: card.position, overall: card.overall,
                               scores: card.scores, change: card.change, sportHint: card.sport,
                               portrait: card.image, lead: 1.3)
        } under: {
            NomineeCountdown(todo: todo, isReleased: isReleased)
        }
        .onAppear { Haptics.success() }
    }

    private var detail: String {
        if isReleased {
            return switch (todo.needsCard, todo.needsPlace) {
            case (true, true): String(localized: "التصويت بدأ. كمّل بطاقتك ومنطقتك وتظهر للفريق على طول.")
            case (true, _): String(localized: "التصويت بدأ. كمّل بطاقتك وتظهر للفريق على طول.")
            default: String(localized: "التصويت بدأ. حدّد منطقتك عشان يبدأ منها إعلانك لو فزت.")
            }
        }
        return switch (todo.needsCard, todo.needsPlace) {
        case (true, true): String(localized: "خطوتين وينزل التصويت للفريق: بطاقتك، ثم المنطقة اللي أنت منها.")
        case (true, _): String(localized: "باقي بطاقتك، وبعدها ينزل التصويت للفريق.")
        default: String(localized: "باقي المنطقة اللي أنت منها، وبعدها ينزل التصويت للفريق.")
        }
    }
}

/// How long he has: until the organizer is told, and after that until the vote
/// goes out without him.
private struct NomineeCountdown: View {
    let todo: MatchAwardTodo
    let isReleased: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(line(at: context.date))
                .font(TamrinFont.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        // The page keeps its height once there is nothing left to count.
        .opacity(isReleased ? 0 : 1)
        .accessibilityHidden(isReleased)
    }

    private func line(at now: Date) -> String {
        if now < todo.deadline {
            return String(localized: "باقي لك \(todo.deadline.countdown(at: now))")
        }
        if now < todo.opensAt {
            return String(localized: "ينزل التصويت بعد \(todo.opensAt.countdown(at: now)) حتى لو ما كمّلت")
        }
        return String(localized: "ينزل التصويت خلال لحظات")
    }
}

extension Date {
    /// What is left until this moment, as «14:32». Never below zero.
    func countdown(at now: Date) -> String {
        Duration.seconds(max(0, timeIntervalSince(now)).rounded(.up))
            .formatted(Duration.TimeFormatStyle(pattern: .minuteSecond, locale: .tamrin))
    }
}

// MARK: - Where he is from

/// The second step. What he picks is what his announcement would open on, so
/// the page plays that opening: the country, then the dive onto his own place
/// with its name set large (`WalkoutMapStage`, the walkout's own shot).
private struct NomineePlacePage: View {
    let step: FlowStep
    /// A place already on this phone that the server does not have.
    let kept: Hometown?
    let save: (Hometown) async throws -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @State private var place: Hometown?
    @State private var onMap: WalkoutPlace?
    @State private var divedAt = Date.now
    @State private var isDiving = false
    @State private var isPicking = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var hadTrouble = false

    /// The walkout's own timing, played faster: there it builds up to a
    /// winner, here it answers a tap. It starts with the country in view and
    /// his place already lit on it, and holds before the shot dissolves.
    private static let line = WalkoutTimeline(hasMap: true)
    private static let from = 1.0
    private static let pace = 2.0
    private static var hold: Double { line.mapOutStart - 0.01 }
    private static var length: Double { (hold - from) / pace }

    private var showsWayOut: Bool { step.isOptional || hadTrouble }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !isDiving)) { context in
                    WalkoutMapStage(place: onMap, t: moment(at: context.date), line: Self.line, size: proxy.size)
                }
                // A place takes the bare country's place, never on top of it.
                .id(place)
                .transition(.opacity)
                if onMap == nil {
                    // Why it is asked. How to answer it is on the picker.
                    Text("لو صرت رجل المباراة، يبدأ إعلانك من المكان اللي أنت منه.")
                        .font(TamrinFont.font(size: 16, weight: .regular))
                        .foregroundStyle(.white.opacity(0.66))
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 28)
                        // Where the place's name will stand.
                        .offset(y: proxy.size.height * 0.33)
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) { controls }
        .toolbar {
            if hasVerticalBar, showsWayOut {
                ToolbarItem(placement: .cancellationAction) { Button("بعدين", action: step.leave) }
            }
        }
        .sheet(isPresented: $isPicking) {
            HometownPicker { choose($0) }
        }
        .onAppear { if let kept, place == nil { choose(kept) } }
        .task(id: divedAt) {
            guard isDiving else { return }
            // Felt as the camera arrives, as in the walkout.
            try? await Task.sleep(for: .seconds((Self.line.markRing - Self.from) / Self.pace))
            guard !Task.isCancelled else { return }
            Haptics.impact(.soft, intensity: 0.7)
            try? await Task.sleep(for: .seconds((Self.hold - Self.line.markRing) / Self.pace + 0.1))
            guard !Task.isCancelled else { return }
            isDiving = false
        }
    }

    private func moment(at date: Date) -> Double {
        guard onMap != nil else { return Self.from }
        guard isDiving else { return Self.hold }
        return min(Self.hold, Self.from + max(0, date.timeIntervalSince(divedAt)) * Self.pace)
    }

    private var topBar: some View {
        ZStack {
            VStack(spacing: 7) {
                Text("من وين طال عمرك؟")
                    .font(TamrinFont.font(size: 17, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                FlowDots(step: step)
            }
            if !hasVerticalBar, showsWayOut {
                HStack {
                    Spacer()
                    FlowLaterButton(action: step.leave)
                }
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .frame(minHeight: 44)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        .animation(.smooth(duration: 0.3), value: showsWayOut)
    }

    /// One button for both halves of it, as on the card's page: first to
    /// choose, then to save.
    private var controls: some View {
        VStack(spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(TamrinFont.footnote).foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            TamrinActionButton(title: place == nil ? String(localized: "اختر مكانك") : String(localized: "حفظ"),
                               isLoading: isSaving, tint: .white, labelColor: .black) {
                if let place { send(place) } else { isPicking = true }
            }
            // Always there, so the button does not jump when it has something
            // to say.
            Button("تغيير المكان") { isPicking = true }
                .buttonStyle(.plain)
                .font(TamrinFont.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .padding(.vertical, 12).contentShape(.rect).padding(.vertical, -12)
                .opacity(place == nil ? 0 : 1)
                .disabled(place == nil || isSaving)
                .accessibilityHidden(place == nil)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .animation(.smooth(duration: 0.25), value: place == nil)
    }

    private func choose(_ picked: Hometown) {
        errorMessage = nil
        // The map finds the region a place falls in by walking every outline,
        // so it is worked out once and kept.
        let next = WalkoutPlace(for: MatchAwardPlayer(id: UUID(), name: "", hometown: picked))
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
            place = picked
            onMap = next
        }
        isDiving = !reduceMotion && next != nil
        divedAt = .now
    }

    private func send(_ place: Hometown) {
        guard !isSaving else { return }
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                try await save(place)
                Haptics.success()
                await step.finished()
            } catch {
                Haptics.error()
                hadTrouble = true
                errorMessage = String(localized: "تعذّر حفظ مكانك. تأكد من الاتصال وحاول مرة ثانية.")
            }
        }
    }
}

// MARK: - Done

/// What came of it: his finished card with his place under it, and the vote.
private struct NomineeDonePage: View {
    let ending: NomineeEnding
    let card: NomineeCard
    let place: String?
    /// Asks the server again what became of the vote.
    let check: () async -> Void
    let vote: () -> Void
    let close: () -> Void

    private var canVote: Bool { ending == .voting(canVote: true) }

    var body: some View {
        NomineePage(action: canVote ? String(localized: "صوّت الحين") : String(localized: "تم"),
                    perform: canVote ? vote : close) {
            NomineeHeading(title: title, detail: detail)
        } art: { band in
            let width = min(260, (band.height - 64) * PlayerCardView.aspectRatio)
            VStack(spacing: 14) {
                PlayerCardView(name: card.name, position: card.position, overall: card.overall, scores: card.scores,
                               portrait: card.image, change: card.change, sportHint: card.sport)
                    .frame(width: width, height: width / PlayerCardView.aspectRatio)
                    .contentShape(.accessibility, .rect)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(String(localized: "بطاقتك"))
                if let place {
                    // Written the way the nominees' places are.
                    Label(place, systemImage: "mappin")
                        .labelStyle(.titleAndIcon)
                        .font(TamrinFont.font(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        } under: {
            Button("تم", action: close)
                .buttonStyle(.plain)
                .font(TamrinFont.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .padding(.vertical, 12).padding(.horizontal, 24).contentShape(.rect).padding(.vertical, -12)
                .opacity(canVote ? 1 : 0)
                .disabled(!canVote)
                .accessibilityHidden(!canVote)
        }
        .animation(.smooth(duration: 0.35), value: ending)
        // The last of the others may finish while he is still looking.
        .task(id: ending) {
            while ending == .waiting, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                await check()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .eventPushReceived)) { _ in
            guard ending == .waiting else { return }
            Task { await check() }
        }
    }

    private var title: String {
        switch ending {
        case .voting: String(localized: "جاهز، والتصويت بدأ 🎉")
        case .waiting, .saved: String(localized: "كذا أنت جاهز ✨")
        case .unfinished: String(localized: "باقي شيء واحد")
        }
    }

    private var detail: String {
        switch ending {
        case .voting: String(localized: "بطاقتك قدّام الفريق الحين. بالتوفيق!")
        case .waiting: String(localized: "ينزل التصويت أول ما يكمّل بقية المرشحين.")
        case .saved: String(localized: "بياناتك محفوظة.")
        case .unfinished: String(localized: "ما قدرنا نكمّل بياناتك كلها. ينزل التصويت بعد شوي حتى لو بقي منها شيء.")
        }
    }
}
