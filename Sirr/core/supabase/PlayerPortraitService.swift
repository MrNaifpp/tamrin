import Foundation
import Supabase
import os

private let portraitLogger = Logger(subsystem: "Sirr", category: "PlayerPortrait")

/// One OpenAI generation, as the `player_portrait_jobs` row the player can read.
struct PlayerPortraitJob: Decodable, Equatable {
    enum Status: String, Decodable { case running, done, failed }
    let id: UUID
    let status: Status
    let resultPath: String?
    let error: String?
    let finishedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, status, error
        case resultPath = "result_path"
        case finishedAt = "finished_at"
    }
}

enum PlayerPortraitStart: Equatable {
    /// A generation is running (just started, or one already running was handed back).
    case started(jobID: UUID, attemptsLeft: Int)
    /// All three tries are spent.
    case noAttempts
}

/// What the card page asks of the server. The debug fixture answers it on the
/// phone (`PlayerPortraitDemoService`), so the whole flow can be tried with no
/// account and no generation.
@MainActor
protocol PlayerPortraitProviding: Sendable {
    func expireStaleJobs() async
    func attemptsLeft() async throws -> Int
    func start(jpeg: Data) async throws -> PlayerPortraitStart
    func job(_ id: UUID) async throws -> PlayerPortraitJob
    func latestUnsavedJob(userId: UUID) async throws -> PlayerPortraitJob?
    func keptResults(userId: UUID) async throws -> [PlayerPortraitJob]
    func result(_ job: PlayerPortraitJob) async throws -> Data
    func publishedCard(userId: UUID) async throws -> Data?
    @discardableResult
    func publishCard(png: Data, userId: UUID) async throws -> String
}

/// Whose portraits the app is dealing with: the server's, or for the demo's own
/// user the ones played on the phone.
@MainActor
enum PlayerPortraits {
    static func service(for user: UUID?) -> any PlayerPortraitProviding {
        #if DEBUG
        if user == HomeDebugMemberFixture.memberFallbackID { return PlayerPortraitDemoService.shared }
        #endif
        return PlayerPortraitService.shared
    }
}

/// The player's side of `supabase/functions/player-portrait`: sends his photo,
/// follows the job, fetches the private result and publishes the finished card.
/// The OpenAI key and the try limit live on the server; nothing here can spend
/// a try the server didn't grant.
@MainActor
final class PlayerPortraitService: PlayerPortraitProviding {
    static let shared = PlayerPortraitService()
    private var client: SupabaseClient { SupabaseClientManager.shared.client }
    private static let privateBucket = "player-portraits-private"
    private static let publicBucket = "player-cards"

    /// Closes the player's card job if it never finished (server-side after
    /// five minutes) and gives its try back.
    func expireStaleJobs() async {
        do { _ = try await client.rpc("expire_my_stale_player_card_jobs").execute() }
        catch { portraitLogger.error("player-portrait: expire failed: \(String(describing: error), privacy: .public)") }
    }

    func attemptsLeft() async throws -> Int {
        try await client.rpc("player_card_attempts_left").execute().value
    }

    func start(jpeg: Data) async throws -> PlayerPortraitStart {
        struct Reply: Decodable { let status: String; let job_id: UUID?; let attempts_left: Int }
        do {
            let reply: Reply = try await client.functions.invoke(
                "player-portrait",
                options: FunctionInvokeOptions(headers: ["Content-Type": "image/jpeg"], body: jpeg)
            )
            guard let jobID = reply.job_id else { return .noAttempts }
            return .started(jobID: jobID, attemptsLeft: reply.attempts_left)
        } catch let FunctionsError.httpError(code, data) where code == 409 {
            portraitLogger.info("player-portrait: no tries left (\(String(data: data, encoding: .utf8) ?? "", privacy: .public))")
            return .noAttempts
        }
    }

    func job(_ id: UUID) async throws -> PlayerPortraitJob {
        let response = try await client.from("player_portrait_jobs")
            .select("id, status, result_path, error, finished_at")
            .eq("id", value: id.uuidString)
            .single()
            .execute()
        return try EventService.makePostgresDecoder().decode(PlayerPortraitJob.self, from: response.data)
    }

    /// The card job the player hasn't saved yet, if any: one still running, or
    /// one that finished after his card was last published. Lets the card page
    /// pick up a portrait that finished while the app was closed.
    func latestUnsavedJob(userId: UUID) async throws -> PlayerPortraitJob? {
        struct Published: Decodable { let player_card_generated_at: Date? }
        let decoder = EventService.makePostgresDecoder()
        let jobs = try decoder.decode([PlayerPortraitJob].self, from: try await client.from("player_portrait_jobs")
            .select("id, status, result_path, error, finished_at")
            .eq("kind", value: "card")
            .order("created_at", ascending: false)
            .limit(1)
            .execute().data)
        guard let job = jobs.first else { return nil }
        switch job.status {
        case .running: return job
        case .failed: return nil
        case .done:
            let rows = try decoder.decode([Published].self, from: try await client.from("users")
                .select("player_card_generated_at")
                .eq("user_id", value: userId.uuidString)
                .limit(1)
                .execute().data)
            guard let published = rows.first?.player_card_generated_at else { return job }
            return (job.finishedAt ?? .distantPast) > published ? job : nil
        }
    }

    func result(_ job: PlayerPortraitJob) async throws -> Data {
        guard let path = job.resultPath else { throw CocoaError(.fileNoSuchFile) }
        return try await client.storage.from(Self.privateBucket).download(path: path)
    }

    /// The portraits made for him that the server still holds, oldest first.
    /// They stay there after he saves, so another phone, or this one after a
    /// reinstall, has all of them to choose from.
    func keptResults(userId: UUID) async throws -> [PlayerPortraitJob] {
        let files = try await client.storage.from(Self.privateBucket)
            .list(path: userId.uuidString.lowercased())
        let kept = Set(files.map { $0.name.lowercased() })
        guard !kept.isEmpty else { return [] }
        let jobs = try EventService.makePostgresDecoder().decode(
            [PlayerPortraitJob].self,
            from: try await client.from("player_portrait_jobs")
                .select("id, status, result_path, error, finished_at")
                .eq("kind", value: "card")
                .eq("status", value: "done")
                .order("created_at", ascending: true)
                .execute().data)
        return jobs.filter { job in
            guard let name = job.resultPath?.split(separator: "/").last else { return false }
            return kept.contains(name.lowercased())
        }
    }

    /// The card his teammates see, for a phone that has nothing else of it.
    func publishedCard(userId: UUID) async throws -> Data? {
        struct Row: Decodable { let player_card_url: String? }
        let rows: [Row] = try await client.from("users")
            .select("player_card_url")
            .eq("user_id", value: userId.uuidString)
            .limit(1)
            .execute().value
        guard let url = rows.first?.player_card_url.flatMap(URL.init(string:)) else { return nil }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Removes every portrait held for him. Only for an account being deleted.
    func discardAllResults(userId: UUID) async {
        let folder = userId.uuidString.lowercased()
        do {
            let bucket = client.storage.from(Self.privateBucket)
            let files = try await bucket.list(path: folder)
            guard !files.isEmpty else { return }
            _ = try await bucket.remove(paths: files.map { "\(folder)/\($0.name)" })
        } catch {
            portraitLogger.error("player-portrait: discard failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Uploads the finished, framed card for teammates to see and points
    /// `users.player_card_url` at it. The server stamps the publish time.
    @discardableResult
    func publishCard(png: Data, userId: UUID) async throws -> String {
        let path = "\(userId.uuidString.lowercased())/card.png"
        try await client.storage.from(Self.publicBucket).upload(
            path,
            data: png,
            // A year: the stored URL carries a version stamp, so a new card is a
            // new URL rather than a stale cached one (see uploadAvatar).
            options: FileOptions(cacheControl: "31536000", contentType: "image/png", upsert: true)
        )
        let base = try client.storage.from(Self.publicBucket).getPublicURL(path: path).absoluteString
        let url = "\(base)?v=\(Int(Date().timeIntervalSince1970))"
        try await client.from("users")
            .update(["player_card_url": url])
            .eq("user_id", value: userId.uuidString)
            .execute()
        return url
    }
}
