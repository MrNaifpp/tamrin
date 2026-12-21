#if DEBUG
import SwiftUI

/// `-demoPlayerSheet N` opens the N-th player of the rating tryout straight in
/// his sheet, so the locked card, the
/// rating flow and the unlock can be checked without walking through Home.
/// 0 to 2 are the photographed card players, 3 the card nobody rated, 4 the
/// card I already rated, 5 onwards the players without a card.
/// Light by default, as the exercise page presents it; `-demoPlayerSheetDark`
/// for the dark page the details overlay presents it on.
struct PlayerSheetDebugScreen: View {
    @State private var feed = HomeStore.preview
    private let member: FeedMember

    init(index: Int) {
        let roster = HomeDebugMemberFixture.ratingTryoutRoster()
        member = roster[min(max(index, 0), roster.count - 1)]
    }

    static var requestedIndex: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-demoPlayerSheet") else { return nil }
        let next = arguments.index(after: flag)
        return next < arguments.endIndex ? Int(arguments[next]) ?? 0 : 0
    }

    private var isLight: Bool {
        !ProcessInfo.processInfo.arguments.contains("-demoPlayerSheetDark")
    }

    var body: some View {
        let member = member
        (isLight ? Color(white: 0.95) : TamrinTheme.page)
            .ignoresSafeArea()
            .sheet(isPresented: .constant(true)) {
                PlayerDetailsSheet(
                    member: member,
                    share: 0,
                    loadRating: { try await feed.playerRating(for: member) },
                    submitRating: { try await feed.submitPlayerRating($0, for: member) }
                )
            }
            .environment(\.colorScheme, isLight ? .light : .dark)
    }
}
#endif

#if DEBUG
extension HomeDebugMemberFixture {
    /// `-demoTeam <uuid>` opens Home on that fixture group instead of the
    /// first one, so a tryout in another group is one tap away.
    static var launchTeamID: UUID {
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-demoTeam"),
           arguments.index(after: flag) < arguments.endIndex,
           let id = UUID(uuidString: arguments[arguments.index(after: flag)]) {
            return id
        }
        return teamID
    }
}
#endif
