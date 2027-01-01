import SwiftUI
import Observation

/// Whether a man-of-the-match vote is waiting for me, and the flow that lets
/// it go.
///
/// The organizer names three and the vote does not go out until each of them
/// has a card and has said where he is from: the ballot is their cards, and
/// the winner's announcement starts from his place. So a nominee who is
/// missing one of them is met by the flow the moment he is in the app,
/// whether he came from the notification or just opened it.
///
/// The server decides all of it (`my_match_award_todo`). This only asks it,
/// at every moment the answer can have changed, and brings the flow up.
@MainActor @Observable
final class MatchAwardNominee {
    static let shared = MatchAwardNominee()

    /// The vote that waits for me. Set from the moment it is known until the
    /// flow is gone, so Home can keep its own prompts back meanwhile.
    private(set) var todo: MatchAwardTodo?
    /// The vote went out without me. What I have left still reaches the
    /// ballot, but nobody waits for it and I may leave it for later.
    private(set) var isReleased = false
    /// Nothing is asked of me now, though the flow came up for something: I
    /// finished on another phone, or the match was called off.
    private(set) var isMoot = false
    private(set) var isShowing = false
    /// Handed to the flow, whose window is outside the app's scene body.
    var scenePhase = ScenePhase.active

    @ObservationIgnored private weak var feed: HomeStore?
    @ObservationIgnored private let cover = OverAppCover()
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// Times in a row the question got no answer.
    @ObservationIgnored private var misses = 0
    @ObservationIgnored private var openCardPages = 0
    /// The award's own page, when it is open under the flow. The vote is then
    /// already there, and the flow only has to get out of its way.
    @ObservationIgnored var awardOnScreen: UUID?

    /// True while the splash or a forced update has the screen: neither is to
    /// be covered.
    @ObservationIgnored var isHeldBack = true {
        didSet {
            guard isHeldBack != oldValue else { return }
            if isHeldBack {
                if isShowing { cover.dismiss() }
            } else if todo != nil {
                bringUp()
            } else {
                Task { await look() }
            }
        }
    }

    // MARK: Asking

    /// What the server said. `unknown` is no answer at all, which must not be
    /// taken for good news.
    enum Answer { case nothing, waiting(MatchAwardTodo), unknown }

    func ask() async -> Answer {
        do {
            guard let todo = try await MatchAwardService.shared.todo(), !todo.needsNothing else { return .nothing }
            return .waiting(todo)
        } catch { return .unknown }
    }

    /// Asks again and brings the flow up if a vote waits for me. `invited`
    /// when he asked for it himself: then it comes up even for a vote he
    /// already put off.
    func look(invited: Bool = false) async {
        // One question at a time: coming to the foreground from a
        // notification asks it twice over.
        while let asking { await asking.value }
        guard feed != nil, !isShowing || !invited else { return }
        let task = Task {
            await take(await ask(), invited: invited)
            asking = nil
        }
        asking = task
        await task.value
    }

    /// Home hands in its store with the first answer.
    func start(with answer: Answer, feed: HomeStore) async {
        self.feed = feed
        misses = 0
        #if DEBUG
        // The demo's match is set up while Home loads, after the question.
        if HomeDebugMemberFixture.isEnabled { return await take(await ask(), invited: false) }
        #endif
        await take(answer, invited: false)
    }

    private func take(_ answer: Answer, invited: Bool) async {
        guard let feed, let user = feed.currentUserID else { return }
        if case .unknown = answer { askLater() } else { misses = 0 }
        switch answer {
        case .unknown:
            return
        case .nothing:
            if isShowing { isMoot = true } else { todo = nil }
        case .waiting(let found):
            if isShowing {
                todo = found
                isReleased = found.isOpen
                isMoot = false
                return
            }
            guard invited || !(found.isOpen && Self.putOff(found.eventId)) else { return }
            guard let left = await sendWhatIsKept(found, user: user, feed: feed) else {
                todo = nil
                NotificationCenter.default.post(name: .matchAwardNomineeFinished, object: nil)
                return
            }
            todo = left
            isReleased = left.isOpen
            isMoot = false
            bringUp()
        }
    }

    /// He opened the app with no signal, and somebody may be waiting for him:
    /// asked again a few times, each later than the last.
    private func askLater() {
        guard !isShowing, misses < 4 else { return }
        misses += 1
        let wait = Double(misses) * 5
        Task {
            try? await Task.sleep(for: .seconds(wait))
            await look()
        }
    }

    /// A card or a place he saved that never got through. He did his part, so
    /// it is sent again before he is asked for it. Answers with what is left
    /// after that, or nil when nothing is.
    private func sendWhatIsKept(_ found: MatchAwardTodo, user: UUID, feed: HomeStore) async -> MatchAwardTodo? {
        var sent = false
        if found.needsCard, let card = PlayerCardLibrary.shared.portrait(for: user) {
            let whole = PlayerPortraitLayout.Placement(rect: CGRect(x: 0, y: 0, width: 1, height: 1))
            let service = PlayerPortraits.service(for: user)
            if let png = PlayerPortraitLayout.render(card, placement: whole, width: 800).pngData(),
               (try? await within(seconds: 20, { try await service.publishCard(png: png, userId: user) })) != nil {
                sent = true
            }
        }
        if found.needsPlace, let place = feed.hometown {
            #if DEBUG
            if HomeDebugMemberFixture.isEnabled { MatchAwardModel.scenarioModel.demoSaved(place: place) }
            #endif
            // The profile knows whose place it is and whether it is still
            // waiting to be sent.
            await feed.uploadHometown()
            sent = true
        }
        guard sent else { return found }
        return switch await ask() {
        case .nothing: nil
        case .waiting(let left): left
        case .unknown: found
        }
    }

    // MARK: The flow

    private func bringUp() {
        guard let todo, !isShowing, !isHeldBack, openCardPages == 0, let feed else { return }
        isShowing = cover.present(onGone: { [weak self] in self?.wentAway() }) { [self] in
            MatchAwardNomineeFlow(feed: feed, nominee: self, todo: todo)
        }
    }

    /// Slides the flow down. One he left with a vote already out does not come
    /// back by itself for that match.
    func leave() {
        if isReleased, let todo { UserDefaults.standard.set(true, forKey: Self.putOffKey(todo.eventId)) }
        cover.dismiss()
    }

    private func wentAway() {
        isShowing = false
        isReleased = false
        isMoot = false
        todo = nil
        NotificationCenter.default.post(name: .matchAwardNomineeFinished, object: nil)
    }

    /// Saves where he is from and waits for the server to have it, unlike the
    /// profile, which sends it on its own time.
    func savePlace(_ place: Hometown) async throws {
        #if DEBUG
        if HomeDebugMemberFixture.isEnabled {
            try await Task.sleep(for: .seconds(0.6))
            feed?.saveHometown(place)
            MatchAwardModel.scenarioModel.demoSaved(place: place)
            return
        }
        #endif
        try await within(seconds: 20) { try await AuthService.shared.updateHometown(place) }
        feed?.saveHometown(place)
    }

    /// The card's own page, opened by himself from the profile. The flow does
    /// not come up over the very thing it would ask for. It looks again when
    /// the page closes, since he may just have finished there.
    func cardPageOpened() { openCardPages += 1 }
    func cardPageClosed() {
        openCardPages = max(0, openCardPages - 1)
        guard openCardPages == 0 else { return }
        Task { await look() }
    }

    /// The organizer can be one of his own three, and is spoken to as such.
    func isMe(_ player: MatchAwardPlayer) -> Bool {
        player.userId != nil && player.userId == feed?.currentUserID
    }

    /// Signed out: what waited was for that account.
    func signedOut() {
        if isShowing { cover.dismiss() } else { todo = nil }
        feed = nil
    }

    #if DEBUG
    /// The demo starts me over while the app is open, and the store keeps its
    /// own copy of my place.
    func demoForgetMyPlace() {
        feed?.hometown = nil
        HomeDebugMemberFixture.forgetMyPlace()
    }
    #endif

    // MARK: On this phone

    private static func putOffKey(_ event: UUID) -> String { "matchAward.nominee.putOff.\(event.uuidString)" }
    private static func putOff(_ event: UUID) -> Bool { UserDefaults.standard.bool(forKey: putOffKey(event)) }

    /// How many steps the flow had when he started it, or 0 if he has not.
    /// Having read what this is about, he is not told again: opening the app
    /// again takes him to the step he was on, and it is still the second of two.
    private static func begunKey(_ event: UUID) -> String { "matchAward.nominee.begun.\(event.uuidString)" }
    static func stepsBegun(_ event: UUID) -> Int { UserDefaults.standard.integer(forKey: begunKey(event)) }
    static func markBegun(_ event: UUID, steps: Int) { UserDefaults.standard.set(steps, forKey: begunKey(event)) }

    /// As if this match had never asked me.
    static func forget(_ event: UUID) {
        UserDefaults.standard.removeObject(forKey: putOffKey(event))
        UserDefaults.standard.removeObject(forKey: begunKey(event))
    }
}

extension Notification.Name {
    /// The nominee's flow is gone. Pages showing that award read it again.
    static let matchAwardNomineeFinished = Notification.Name("tamrin.matchAwardNomineeFinished")
}
