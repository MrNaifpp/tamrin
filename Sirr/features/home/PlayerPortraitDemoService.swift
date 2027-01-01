#if DEBUG
import UIKit

/// The portrait server, played on the phone for the fixture's own user. Three
/// tries, each handing back another of the bundled demo cutouts after a few
/// seconds. The tries it has spent survive a relaunch, as the real ones do.
///
/// `-demoPortraitReset` starts over with no portraits and all three tries;
/// `-demoPortraitSeconds 2` shortens the wait.
@MainActor
final class PlayerPortraitDemoService: PlayerPortraitProviding {
    static let shared = PlayerPortraitDemoService()
    private static let assets = ["MatchAwardDemoAhmed", "MatchAwardDemoLoai", "MatchAwardDemoMorad"]
    private static let spentKey = "demo.playerPortrait.spent"
    private static let startedKey = "demo.playerPortrait.startedAt"
    private let defaults = UserDefaults.standard

    private init() {
        guard ProcessInfo.processInfo.arguments.contains("-demoPortraitReset") else { return }
        startOver()
    }

    /// No portraits, no card, no profile picture, and all three tries back.
    func startOver() {
        defaults.removeObject(forKey: Self.spentKey)
        defaults.removeObject(forKey: Self.startedKey)
        PlayerCardAlbum.erase(for: HomeDebugMemberFixture.memberFallbackID)
        PlayerCardLibrary.shared.erase(for: HomeDebugMemberFixture.memberFallbackID)
        HomeStore.forgetDemoPhoto()
    }

    private var spent: Int { defaults.integer(forKey: Self.spentKey) }
    private var wait: Double {
        let asked = defaults.double(forKey: "demoPortraitSeconds")
        return asked > 0 ? asked : 6
    }

    private static func id(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "DE300000-0000-4000-8000-%012d", index))!
    }

    private func job(at index: Int) -> PlayerPortraitJob {
        let started = Date(timeIntervalSinceReferenceDate: defaults.double(forKey: Self.startedKey))
        let running = index == spent - 1 && Date.now.timeIntervalSince(started) < wait
        return PlayerPortraitJob(id: Self.id(index), status: running ? .running : .done,
                                 resultPath: running ? nil : "demo/\(index).png", error: nil,
                                 finishedAt: running ? nil : Date(timeIntervalSinceReferenceDate: Double(index)))
    }

    func expireStaleJobs() async {}
    func attemptsLeft() async throws -> Int { max(0, Self.assets.count - spent) }

    func start(jpeg: Data) async throws -> PlayerPortraitStart {
        guard spent < Self.assets.count else { return .noAttempts }
        defaults.set(spent + 1, forKey: Self.spentKey)
        defaults.set(Date.now.timeIntervalSinceReferenceDate, forKey: Self.startedKey)
        return .started(jobID: Self.id(spent - 1), attemptsLeft: Self.assets.count - spent)
    }

    func job(_ id: UUID) async throws -> PlayerPortraitJob {
        guard let index = (0..<spent).first(where: { Self.id($0) == id }) else { throw CocoaError(.fileNoSuchFile) }
        return job(at: index)
    }

    func latestUnsavedJob(userId: UUID) async throws -> PlayerPortraitJob? {
        guard spent > 0 else { return nil }
        let latest = job(at: spent - 1)
        return latest.status == .running ? latest : nil
    }

    func keptResults(userId: UUID) async throws -> [PlayerPortraitJob] {
        (0..<spent).map(job(at:)).filter { $0.status == .done }
    }

    func result(_ job: PlayerPortraitJob) async throws -> Data {
        guard let index = (0..<Self.assets.count).first(where: { Self.id($0) == job.id }),
              let data = UIImage(named: Self.assets[index])?.pngData() else { throw CocoaError(.fileNoSuchFile) }
        return data
    }

    func publishedCard(userId: UUID) async throws -> Data? { nil }

    /// `-demoPublishFails 2`: the first two saves do not get through.
    private var failuresLeft = UserDefaults.standard.integer(forKey: "demoPublishFails")

    func publishCard(png: Data, userId: UUID) async throws -> String {
        try await Task.sleep(for: .seconds(0.6))
        if failuresLeft > 0 {
            failuresLeft -= 1
            throw URLError(.notConnectedToInternet)
        }
        MatchAwardModel.scenarioModel.demoSaved(card: true)
        return "demo"
    }
}
#endif
