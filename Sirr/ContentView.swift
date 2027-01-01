//
//  ContentView.swift
//  Sirr
//
//  Created by فارس أبومالح on 07/04/1447 AH.
//

import Combine
import SwiftUI
import UIKit

enum AuthScreen: Hashable {
    case login
    case signup
}

struct ContentView: View {
    var isLaunching = false
    @StateObject private var appState = AppState()
    @StateObject private var updateGate = AppUpdateGate()
    #if DEBUG
    @State private var matchAwardDemo = MatchAwardModel.demo()
    @State private var paymentArchivePreview = HomeStore.paymentArchivePreview
    @State private var paymentRequestPreview = HomeStore.paymentRequestPreview
    @State private var guestOnlyRegistrationPreview = HomeStore.guestOnlyRegistrationPreview
    @State private var guestAttributionPreview = HomeStore.guestAttributionPreview
    @State private var teamIconPreview = HomeStore.preview
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @State private var authPath = NavigationPath()
    /// Event the user was trying to join when prompted to log in. Held across
    /// the login flow so we can route to it once authenticated.
    @State private var pendingEventId: UUID?
    /// Invite code the user was trying to use when prompted to log in.
    @State private var pendingJoinCode: String?

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoMatchAward") {
            MatchAwardFlowView(eventID: matchAwardDemo.eventID, model: matchAwardDemo)
                .background {
                    // A stand-in for the exercise page the cover opens over.
                    ZStack {
                        Image(exerciseArt: "ExerciseArt3")
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                        OverPageGround()
                    }
                    .ignoresSafeArea()
                }
        } else if ProcessInfo.processInfo.arguments.contains("-demoPaymentArchive") {
            DesignerHomeView(appState: appState, feed: paymentArchivePreview)
        } else if ProcessInfo.processInfo.arguments.contains("-demoGuestOnlyDetailScreen") {
            EventDetailView(
                feed: guestOnlyRegistrationPreview,
                occurrence: guestOnlyRegistrationPreview.occurrences[0],
                artName: "ExerciseArt3"
            )
        } else if ProcessInfo.processInfo.arguments.contains("-demoGuestOnlyRegistrationScreen") {
            EventDetailView(
                feed: guestOnlyRegistrationPreview,
                occurrence: guestOnlyRegistrationPreview.occurrences[0],
                artName: "ExerciseArt3",
                initiallyShowsGuestOnlyRegistration: true
            )
        } else if ProcessInfo.processInfo.arguments.contains("-demoGuestRegistrationScreen") {
            EventDetailView(
                feed: paymentRequestPreview,
                occurrence: paymentRequestPreview.occurrences[0],
                artName: "ExerciseArt3",
                initiallyShowsGuestRegistration: true
            )
        } else if ProcessInfo.processInfo.arguments.contains("-demoGuestAttributionScreen") {
            EventDetailView(
                feed: guestAttributionPreview,
                occurrence: guestAttributionPreview.occurrences[0],
                artName: "ExerciseArt3"
            )
        } else if ProcessInfo.processInfo.arguments.contains("-demoTeamIconScreen") {
            TeamDetailView(feed: teamIconPreview)
        } else if ProcessInfo.processInfo.arguments.contains("-demoPaymentRequestScreen") {
            EventDetailView(
                feed: paymentRequestPreview,
                occurrence: paymentRequestPreview.occurrences[0],
                artName: "ExerciseArt3"
            )
        } else if ProcessInfo.processInfo.arguments.contains("-demoLineupScreen") {
            LineupDebugScreen()
        } else if let index = PlayerSheetDebugScreen.requestedIndex {
            PlayerSheetDebugScreen(index: index)
        } else if ProcessInfo.processInfo.arguments.contains("-demoVolleyLineupScreen") {
            // The same editor on a volleyball court: no positions, and a
            // player dropped on a teammate trades places with him.
            LineupDebugScreen(sport: "volleyball")
        } else if ProcessInfo.processInfo.arguments.contains("-demoPlayerCard") {
            // The card's wait, on its own. `-playerCardRevealAfter 9` has a
            // stand-in portrait come in after that many seconds.
            PlayerCardPage.preview("processing")
                .background(Color(white: 0.4).ignoresSafeArea())
        } else if ProcessInfo.processInfo.arguments.contains("-demoPlayerCardSaved") {
            // The saved card and its share row. `-playerCardShareDump` also
            // writes the four shared images to the app's temporary folder.
            PlayerCardPage.preview("saved", portrait: PlayerCardAssembly.demoPortrait)
                .background(Color(white: 0.4).ignoresSafeArea())
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-playerCardShareDump") {
                        PlayerCardExportView.dumpDemo()
                    }
                }
        } else if ProcessInfo.processInfo.arguments.contains("-demoCardAnnouncement") {
            // The man-of-the-match announcement on its own;
            // `-cardAnnouncementStep 2` opens on a later page. On the real
            // Home, `-player-card.announcement.seen NO` shows it again.
            PlayerCardAnnouncementCover(feed: .preview) {}
                .background(Color(white: 0.4).ignoresSafeArea())
        } else if ProcessInfo.processInfo.arguments.contains("-demoPlayerCardStrip") {
            PlayerCardAssemblyStrip()
        } else {
            productionContent
        }
        #else
        productionContent
        #endif
    }

    private var productionContent: some View {
        ZStack {
            Group {
                if appState.isLoggedIn, appState.authVM.isNewUserAfterOTP {
                    SignupView(vm: appState.authVM, onBack: nil, isPostOTP: true, onComplete: {
                        appState.authVM.clearNewUserAfterOTP()
                    })
                } else if appState.isLoggedIn || isDebugMemberFixtureEnabled {
                    // Designer Home feed, now wired to Supabase via HomeStore
                    // (workspaces / events / participants / profile).
                    DesignerHomeView(appState: appState)
                        .environment(\.canPromptForNotifications,
                                     !isLaunching && updateGate.required == nil
                                     && appState.deepLinkJoinCode == nil && appState.deepLinkEventId == nil)
                } else {
                    NavigationStack(path: $authPath) {
                        LoginOnbord(vm: appState.authVM, onNavigateToLogin: { authPath.append(AuthScreen.login) })
                            .navigationDestination(for: AuthScreen.self) { screen in
                                if screen == .login {
                                    LoginView(vm: appState.authVM)
                                } else if screen == .signup {
                                    SignupView(vm: appState.authVM, onBack: { authPath.removeLast() })
                                }
                            }
                    }
                }
            }

            if let deepId = appState.deepLinkEventId, !appState.isLoggedIn, appState.sessionChecked,
               !isDebugFixtureEvent(deepId) {
                SharedEventView(
                    eventId: deepId,
                    isLoggedIn: false,
                    onDismiss: {
                        appState.deepLinkEventId = nil
                    },
                    onRequestLogin: {
                        // Remember the event so we can open it after login.
                        pendingEventId = deepId
                        appState.deepLinkEventId = nil
                        // Land on LoginOnbord (the real login entry with Apple /
                        // Google sign-in), not the bare email LoginView. Clearing
                        // the sheet reveals the onboarding root of the stack.
                        authPath = NavigationPath()
                    }
                )
                .transition(.move(edge: .bottom))
            }

            if let code = appState.deepLinkJoinCode, joinsAsSignedIn(code), appState.sessionChecked {
                JoinWorkspaceView(
                    code: code,
                    isLoggedIn: true,
                    onDismiss: { appState.deepLinkJoinCode = nil },
                    onRequestLogin: {},
                    onJoined: { wsId in
                        appState.currentWorkspaceId = wsId
                    }
                )
                .transition(.move(edge: .bottom))
            }

            if let code = appState.deepLinkJoinCode, !joinsAsSignedIn(code), appState.sessionChecked {
                JoinWorkspaceView(
                    code: code,
                    isLoggedIn: false,
                    onDismiss: { appState.deepLinkJoinCode = nil },
                    onRequestLogin: {
                        pendingJoinCode = code
                        appState.deepLinkJoinCode = nil
                        authPath = NavigationPath()
                    },
                    onJoined: { _ in }
                )
                .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: appState.deepLinkEventId != nil || appState.deepLinkJoinCode != nil)
        .task(id: appState.sessionChecked) {
            guard appState.sessionChecked, !appState.isLoggedIn else { return }
            await WorkoutLiveActivityManager.shared.synchronize(next: nil)
        }
        .onChange(of: appState.isLoggedIn) { loggedIn in
            guard loggedIn else {
                // Signed out: drop any stale deep-link so overlays don't
                // reappear over the login screen and error out.
                appState.deepLinkEventId = nil
                appState.deepLinkJoinCode = nil
                pendingEventId = nil
                pendingJoinCode = nil
                MatchAwardNominee.shared.signedOut()
                Task { await WorkoutLiveActivityManager.shared.synchronize(next: nil) }
                return
            }
            // Resume whichever deep link was pending before login.
            if let id = pendingEventId {
                pendingEventId = nil
                appState.deepLinkEventId = id
            }
            if let code = pendingJoinCode {
                pendingJoinCode = nil
                appState.deepLinkJoinCode = code
            }
        }
        .onReceive(DeepLinkRouter.shared.$pendingURL) { url in
            guard let url else { return }
            appState.handleDeepLink(url)
            DeepLinkRouter.shared.clear()
        }
        .onReceive(appState.$deepLinkDirections.compactMap { $0 }) { destination in
            appState.deepLinkDirections = nil
            guard let url = EventDirectionsProvider.hudhud.url(for: destination) else { return }
            UIApplication.shared.open(url)
        }
        // Outermost on purpose: the gate has to cover the deep-link overlays
        // above as well, or an invite link would be a way around it.
        .sheet(item: updateGate.presentation) { config in
            ForceUpdateSheet(storeURL: URL(string: config.updateUrl))
        }
        .task { await updateGate.refresh() }
        // The nominee's flow has a window of its own over all of this. The
        // splash and a forced update are the two things it must not cover.
        .onChange(of: isLaunching || updateGate.required != nil, initial: true) { _, held in
            MatchAwardNominee.shared.isHeldBack = held
        }
        .onChange(of: scenePhase) { _, phase in
            // Re-check on foreground too. Without this, a session left open
            // for days never sees the floor move.
            guard phase == .active else { return }
            Task { await updateGate.refresh() }
        }
    }

    /// The deterministic Home fixture is an explicit launch-only testing mode.
    /// Let it reach Home without creating a real Supabase session so the member
    /// journey — including anonymous ratings — can be exercised safely offline.
    private var isDebugMemberFixtureEnabled: Bool {
        #if DEBUG
        HomeDebugMemberFixture.isEnabled
        #else
        false
        #endif
    }

    /// A fixture exercise exists only on this device. Home opens it, signed in
    /// or not; the public sheet would ask the server about an id it never saw.
    private func isDebugFixtureEvent(_ id: UUID) -> Bool {
        #if DEBUG
        HomeDebugMemberFixture.isLocalEventID(id)
        #else
        false
        #endif
    }

    /// Which of the two join screens an invite link opens. The fixture's own
    /// invite codes answer locally, so they get the signed-in one even on a
    /// simulator that never logged in; the other would only offer a login.
    private func joinsAsSignedIn(_ code: String) -> Bool {
        if appState.isLoggedIn { return true }
        #if DEBUG
        return HomeDebugMemberFixture.isJoinCode(code)
        #else
        return false
        #endif
    }
}

#if DEBUG
/// A deterministic editor route for checking the dense two-team layout and
/// drag interactions without walking through the event-detail transition.
private struct LineupDebugScreen: View {
    @State private var feed: HomeStore
    private let occurrence: FeedOccurrence

    /// `sport` is the value the database stores for the group. The editor
    /// reads it off the exercise's group, so this one preview serves both the
    /// pitch and the volleyball court.
    init(sport: String = "soccer") {
        let preview = HomeStore.paymentRequestPreview
        if !preview.teams.isEmpty { preview.teams[0].sport = sport }
        let occurrence = preview.occurrences[0]
        // Exercise the fresh-creation path. It now reaches the two teams on
        // its own, so seeding a saved plan would hide a regression in that flow.
        LineupStore.clear(eventID: occurrence.id)
        // The cache is the only thing to clear: this screen's exercise exists
        // on no server, so there is nothing behind it to delete.
        _feed = State(initialValue: preview)
        self.occurrence = occurrence
    }

    var body: some View {
        LineupFlowView(
            feed: feed,
            occurrence: occurrence,
            artName: "ExerciseArt3",
            onFinish: { _ in }
        )
    }
}
#endif


#Preview {
    ContentView()
}
