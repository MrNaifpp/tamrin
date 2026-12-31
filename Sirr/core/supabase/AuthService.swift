//
//  AuthService.swift
//  Sirr
//
//  Created by naif ali alshahrani on 11/08/1447 AH.
//

import Supabase
import Foundation
import os

private let authLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Sirr", category: "AuthService")

/// Row for the public.users table (user_id, name, position, optional avatar_url, optional STC Pay number).
struct UserRecord: Codable {
    let userId: UUID
    let name: String
    let position: String
    let avatarUrl: String?
    let stcPayNumber: String?
    var hometownName: String?
    var hometownLatitude: Double?
    var hometownLongitude: Double?
    var hometownBoundary: HometownBoundary?
    /// His published card, when he has one.
    var playerCardUrl: String?

    /// Where he says he is from, when he has said it.
    var hometown: Hometown? {
        guard let hometownName, let hometownLatitude, let hometownLongitude else { return nil }
        return Hometown(name: hometownName, latitude: hometownLatitude, longitude: hometownLongitude,
                        boundary: hometownBoundary)
    }

    init(userId: UUID, name: String, position: String, avatarUrl: String?, stcPayNumber: String? = nil) {
        self.userId = userId
        self.name = name
        self.position = position
        self.avatarUrl = avatarUrl
        self.stcPayNumber = stcPayNumber
    }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case name
        case position = "postion"
        case avatarUrl = "avatar_url"
        case stcPayNumber = "stc_pay_number"
        case hometownName = "hometown_name"
        case hometownLatitude = "hometown_lat"
        case hometownLongitude = "hometown_lng"
        case hometownBoundary = "hometown_boundary"
        case playerCardUrl = "player_card_url"
    }
}

/// Payload for the hometown columns alone. Kept apart from the name update so
/// a server without these columns yet can't take the name save down with it.
private struct UpdateHometownPayload: Encodable {
    let name: String?
    let latitude: Double?
    let longitude: Double?
    let regionId: String?
    /// The place's border, written with it (null clears it).
    /// `includesBoundary` false leaves the column out, for a server without
    /// `hometown_boundary` yet (20261219110000).
    var boundary: HometownBoundary? = nil
    var includesBoundary = true

    enum CodingKeys: String, CodingKey {
        case name = "hometown_name"
        case latitude = "hometown_lat"
        case longitude = "hometown_lng"
        case regionId = "hometown_region_id"
        case boundary = "hometown_boundary"
    }

    // Nil is written as null: clearing the place has to reach the row.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(latitude, forKey: .latitude)
        try c.encode(longitude, forKey: .longitude)
        try c.encode(regionId, forKey: .regionId)
        if includesBoundary { try c.encode(boundary, forKey: .boundary) }
    }
}

/// Payload for updating a user row (name, position, avatar_url only).
private struct UpdateUserPayload: Encodable {
    let name: String
    let position: String
    /// Nil leaves the picture on file alone. `removesAvatar` empties it.
    let avatarUrl: String?
    var removesAvatar = false

    enum CodingKeys: String, CodingKey {
        case name
        case position = "postion"
        case avatarUrl = "avatar_url"
    }

    // A nil is left out of the update, so removing has to be written as null.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(position, forKey: .position)
        if removesAvatar { try c.encodeNil(forKey: .avatarUrl) }
        else { try c.encodeIfPresent(avatarUrl, forKey: .avatarUrl) }
    }
}

/// Payload for the picture alone, when nothing else about him changed. Nil
/// empties it.
private struct UpdateAvatarPayload: Encodable {
    let avatarUrl: String?

    enum CodingKeys: String, CodingKey {
        case avatarUrl = "avatar_url"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(avatarUrl, forKey: .avatarUrl)
    }
}

/// Payload for updating only the STC Pay number (normalized canonical form).
private struct UpdateSTCPayPayload: Encodable {
    let stcPayNumber: String?

    enum CodingKeys: String, CodingKey {
        case stcPayNumber = "stc_pay_number"
    }
}

/// Name-only insert for the Apple sign-in path, which runs before the profile
/// step and so may have no row yet. `postion` is `not null default ''` in the
/// schema, so leaving it out is valid.
private struct AppleNamePayload: Encodable {
    let userId: UUID
    let name: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case name
    }
}

/// Name-only update for the Apple sign-in path, so storing the name Apple sent
/// cannot clobber a position or avatar the row already has.
private struct AppleNameUpdate: Encodable {
    let name: String
}

/// Decodes the `user_id` PostgREST hands back from an update with `.select()`.
/// An empty array means no row matched, which is how the update-then-insert
/// paths below tell "updated" from "does not exist yet".
private struct UserIdRow: Decodable {
    let userId: UUID

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
    }
}

final class AuthService {
    static let shared = AuthService()
    private let client = SupabaseClientManager.shared.client

    // Sign Up
    func signUp(email: String, password: String) async throws {
        do {
            try await client.auth.signUp(email: email, password: password)
            authLogger.info("API signUp succeeded")
        } catch {
            authLogger.error("API signUp failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    // Anonymous sign-in (creates auth user so we can create a profile)
    func signInAnonymously() async throws {
        do {
            _ = try await client.auth.signInAnonymously()
            authLogger.info("API signInAnonymously succeeded")
        } catch {
            authLogger.error("API signInAnonymously failed: \(error.localizedDescription)")
            throw error
        }
    }

    // Create or update user row (users table). Call after sign-in.
    func createOrUpdateProfile(fullName: String, preferredPosition: String, avatarUrl: String?) async throws {
        do {
            let session = try await client.auth.session
            let userId = session.user.id
            let record = UserRecord(
                userId: userId,
                name: fullName,
                position: preferredPosition,
                avatarUrl: avatarUrl
            )
            // Update first, insert only when nothing matched. The Apple sign-in
            // path may already have created this row, so a plain insert can
            // collide — but upsert is not an option either: public.users was
            // created by hand and its user_id carries no unique constraint, so
            // ON CONFLICT fails with 42P10. This works either way.
            let created = try await updateThenInsertProfile(
                userId: userId,
                record: record,
                update: UpdateUserPayload(name: fullName, position: preferredPosition, avatarUrl: avatarUrl)
            )
            authLogger.info("API createOrUpdateProfile succeeded (inserted: \(created))")
        } catch {
            authLogger.error("API createOrUpdateProfile failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// Writes the caller's profile row without an ON CONFLICT target: updates
    /// first, inserts only when the update matched nothing. Returns true when a
    /// row was inserted.
    ///
    /// Needed because `public.users` was created by hand and its `user_id` has no
    /// unique constraint in this project, so `upsert(onConflict:)` fails with
    /// 42P10 "no unique or exclusion constraint matching the ON CONFLICT
    /// specification". Add the primary key and this can go back to a plain upsert.
    private func updateThenInsertProfile(
        userId: UUID,
        record: UserRecord,
        update: UpdateUserPayload
    ) async throws -> Bool {
        // .select() makes the update return the rows it touched, which is how we
        // tell "updated" from "no such row" — PostgREST reports no count otherwise.
        let touched: [UserIdRow] = try await client
            .from("users")
            .update(update)
            .eq("user_id", value: userId)
            .select("user_id")
            .execute()
            .value
        guard touched.isEmpty else { return false }

        try await client
            .from("users")
            .insert(record)
            .execute()
        return true
    }

    /// Reads identity from the cached/authenticated session without depending
    /// on the optional public profile row being reachable.
    func getCurrentUserID() async throws -> UUID {
        let session = try await client.auth.session
        return session.user.id
    }

    /// Fetch the current user's row from public.users. Returns nil if not found or no session.
    func getCurrentUserProfile() async throws -> UserRecord? {
        let session = try await client.auth.session
        let userId = session.user.id
        do {
            let rows: [UserRecord] = try await client
                .from("users")
                .select()
                .eq("user_id", value: userId)
                .limit(1)
                .execute()
                .value
            authLogger.info("API getCurrentUserProfile succeeded (found: \(!rows.isEmpty))")
            return rows.first
        } catch {
            authLogger.error("API getCurrentUserProfile failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// Update only the STC Pay number on the current user's row.
    /// Pass nil to clear it. Caller is responsible for normalizing to canonical form.
    func updateSTCPayNumber(_ canonical: String?) async throws {
        let session = try await client.auth.session
        let userId = session.user.id
        let payload = UpdateSTCPayPayload(stcPayNumber: canonical)
        do {
            try await client
                .from("users")
                .update(payload)
                .eq("user_id", value: userId)
                .execute()
            authLogger.info("API updateSTCPayNumber succeeded (cleared: \(canonical == nil))")
        } catch {
            authLogger.error("API updateSTCPayNumber failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// Update the current user's row (name, position, avatar_url).
    /// A nil `avatarUrl` leaves the picture as it is; `removesAvatar` clears it.
    func updateProfile(name: String, position: String, avatarUrl: String?, removesAvatar: Bool = false) async throws {
        let session = try await client.auth.session
        let userId = session.user.id
        let payload = UpdateUserPayload(name: name, position: position, avatarUrl: avatarUrl, removesAvatar: removesAvatar)
        do {
            try await client
                .from("users")
                .update(payload)
                .eq("user_id", value: userId)
                .execute()
            authLogger.info("API updateProfile succeeded (avatarUrl: \(avatarUrl ?? "nil", privacy: .public))")
        } catch {
            // saveProfile calls this behind `try?`, so an error here leaves no
            // trace anywhere else.
            authLogger.error("API updateProfile failed: \(String(describing: error), privacy: .public)")
            if let e = error as? URLError {
                authLogger.error("URLError: \(String(describing: e), privacy: .public)")
            }
            throw error
        }
    }

    /// Points the current user's row at a picture already uploaded.
    func updateAvatar(_ url: String) async throws {
        let userId = try await client.auth.session.user.id
        do {
            try await client.from("users").update(UpdateAvatarPayload(avatarUrl: url)).eq("user_id", value: userId).execute()
        } catch {
            authLogger.error("API updateAvatar failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Whether the picture at this address is gone. Only the server saying so
    /// counts: offline, or any other refusal, is no reason to drop it.
    func isAvatarMissing(_ address: String) async -> Bool {
        guard let url = URL(string: address), let (body, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode != 200 else { return false }
        struct Refusal: Decodable { let message: String }
        return (try? JSONDecoder().decode(Refusal.self, from: body))?.message == "Object not found"
    }

    /// Empties the current user's picture column if it still holds this address.
    func clearAvatar(_ address: String) async throws {
        let userId = try await client.auth.session.user.id
        try await client.from("users").update(UpdateAvatarPayload(avatarUrl: nil))
            .eq("user_id", value: userId).eq("avatar_url", value: address).execute()
    }

    /// He removed the picture his card gave his profile. Kept with the account
    /// and not only on the phone, so his next one does not put it back.
    var turnedDownCardPhoto: Bool { client.auth.currentUser?.userMetadata["card_photo_off"]?.boolValue ?? false }

    func setTurnedDownCardPhoto(_ value: Bool) async {
        guard value != turnedDownCardPhoto else { return }
        do { try await client.auth.update(user: UserAttributes(data: ["card_photo_off": .bool(value)])) }
        catch { authLogger.error("API setTurnedDownCardPhoto failed: \(String(describing: error), privacy: .public)") }
    }

    /// Saves where the current user is from, or clears it.
    func updateHometown(_ hometown: Hometown?) async throws {
        let userId = try await client.auth.session.user.id
        var payload = UpdateHometownPayload(name: hometown?.name, latitude: hometown?.latitude,
                                            longitude: hometown?.longitude, regionId: hometown?.regionId,
                                            boundary: hometown?.boundary)
        do {
            do {
                try await client.from("users").update(payload).eq("user_id", value: userId).execute()
            } catch where String(describing: error).contains("hometown_boundary") {
                // A server without the border column yet still saves the
                // place itself; the walkout then lights his region.
                authLogger.error("API updateHometown with boundary failed, retrying without: \(String(describing: error), privacy: .public)")
                payload.includesBoundary = false
                try await client.from("users").update(payload).eq("user_id", value: userId).execute()
            }
        } catch {
            authLogger.error("API updateHometown failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Upload avatar image to storage bucket tamrin-stg; returns public URL or nil on failure.
    ///
    /// The path is the user's id, so every photo after the first is a
    /// replacement: without `upsert` the storage API rejects it as a duplicate
    /// and the new picture silently never leaves the device. And because the
    /// URL never changes either, the stored one carries a version stamp — the
    /// caches downstream (AsyncImage, URLCache) key on it, and would otherwise
    /// keep serving the picture the user just replaced.
    ///
    /// `fromCard` marks the URL of a picture his card gave him (`CardPhoto`).
    func uploadAvatar(userId: UUID, imageData: Data, fromCard: Bool = false) async -> String? {
        let bucketName = "tamrin-stg"
        let path = "\(userId.uuidString).jpg"
        do {
            try await client.storage
                .from(bucketName)
                .upload(
                    path,
                    data: imageData,
                    // A year, not the SDK's one-hour default. Every device
                    // was re-fetching every avatar it could see once an hour,
                    // which is what turned a 23 MB bucket into 7.75 GB of
                    // egress. Safe to cache this hard because the URL below
                    // carries a version stamp: a replacement is a different
                    // URL, not a stale one.
                    options: FileOptions(
                        cacheControl: "31536000",
                        contentType: "image/jpeg",
                        upsert: true
                    )
                )
            let url = try? client.storage.from(bucketName).getPublicURL(path: path).absoluteString
            authLogger.info("API uploadAvatar succeeded (url: \(url ?? "nil", privacy: .public))")
            return url.map { "\($0)?v=\(Int(Date().timeIntervalSince1970))" + (fromCard ? "&\(CardPhoto.mark)" : "") }
        } catch {
            // Public, and the whole error rather than its localized summary: a
            // storage refusal (missing bucket, RLS) says nothing useful in
            // `localizedDescription`, and this call swallows the failure —
            // the log is the only place the reason survives.
            authLogger.error("API uploadAvatar failed: \(String(describing: error), privacy: .public)")
            if let e = error as? URLError {
                authLogger.error("URLError: \(String(describing: e), privacy: .public)")
            }
            return nil
        }
    }

    /// Remove the current user's avatar from storage. Returns false if the file
    /// was still there afterwards.
    ///
    /// Goes through the storage API rather than deleting the `storage.objects`
    /// row: the SQL route drops only the metadata and leaves the blob behind in
    /// the backend, which is not what "delete my photo" means.
    @discardableResult
    func deleteAvatar(userId: UUID) async -> Bool {
        let bucketName = "tamrin-stg"
        let path = "\(userId.uuidString).jpg"
        do {
            _ = try await client.storage.from(bucketName).remove(paths: [path])
            authLogger.info("API deleteAvatar succeeded")
            return true
        } catch {
            authLogger.error("API deleteAvatar failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    // Login
    func signIn(email: String, password: String) async throws {
        do {
            try await client.auth.signIn(email: email, password: password)
            authLogger.info("API signIn succeeded")
        } catch {
            authLogger.error("API signIn failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    // Logout
    func signOut() async throws {
        do {
            try await client.auth.signOut()
            authLogger.info("API signOut succeeded")
        } catch {
            authLogger.error("API signOut failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Thrown when the account still owns a group other people are in. The
    /// server refuses in that case rather than cascading the group away, and
    /// the UI turns this into an instruction the user can act on.
    struct OwnsSharedWorkspaceError: LocalizedError {
        var errorDescription: String? {
            String(localized: "لديك تمرين فيه أعضاء آخرون. احذف التمرين أو انقل ملكيته أولًا، ثم احذف الحساب.")
        }
    }

    /// Delete the signed-in account. The `delete_account` RPC strips every
    /// personal field, blocks sign-in and unlinks the identities, while leaving
    /// one anonymous users row behind so the event and payment history other
    /// members share does not go with it. The local session is then dropped so
    /// the app returns to the login flow.
    func deleteAccount() async throws {
        let userID = try? await getCurrentUserID()
        do {
            try await client.rpc("delete_account").execute()
            authLogger.info("API deleteAccount succeeded")
        } catch {
            if "\(error)".contains("OWNS_SHARED_WORKSPACE") {
                authLogger.error("API deleteAccount blocked: owns a shared workspace")
                throw OwnsSharedWorkspaceError()
            }
            authLogger.error("API deleteAccount failed: \(error.localizedDescription)")
            throw error
        }

        // The portraits made for his card outlive the card's saving, so they
        // go with the account, here and on the server. So does the profile
        // picture: the card may have put it up without his asking.
        if let userID {
            await deleteAvatar(userId: userID)
            await PlayerPortraitService.shared.discardAllResults(userId: userID)
            PlayerCardAlbum.erase(for: userID)
        }

        // Sign-in is already blocked server-side, so this is about clearing the
        // stored session and returning to the login flow.
        try? await client.auth.signOut()
    }

    // Current session
    func session() async throws -> Session? {
        do {
            let s = try await client.auth.session
            authLogger.info("API session succeeded")
            return s
        } catch {
            authLogger.error("API session failed: \(error.localizedDescription)")
            throw error
        }
    }

    // Request OTP (sends code to email)
    func requestOTP(email: String) async throws {
        do {
            try await client.auth.signInWithOTP(email: email)
            authLogger.info("API requestOTP succeeded")
        } catch {
            authLogger.error("API requestOTP failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// Exchange an Apple identity token for a Supabase session. Returns true if new user.
    func signInWithApple(idToken: String, nonce: String) async throws -> Bool {
        do {
            try await client.auth.signInWithIdToken(
                credentials: .init(provider: .apple, idToken: idToken, nonce: nonce)
            )
            let isNew = await isNewUserFromUsersTable()
            authLogger.info("API signInWithApple succeeded (isNewUser: \(isNew))")
            return isNew
        } catch {
            authLogger.error("API signInWithApple failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// Stores the name Apple hands back and returns what the profile step should
    /// prefill, so the user is never asked to retype what Apple already sent
    /// (App Review guideline 4 — Design).
    ///
    /// Apple populates `fullName`/`email` **only on the first authorization** for
    /// an Apple ID; every later sign-in returns nil. A name arriving here must
    /// therefore be persisted at once or it is lost for good. Preference order:
    ///
    ///   1. a name already on the row — the user may have edited it themselves,
    ///      so it outranks anything we could derive
    ///   2. the name Apple just sent, which we persist
    ///   3. the local part of the email, as a prefill only — never written,
    ///      because it is a guess rather than something Apple or the user stated
    ///
    /// Returns "" only when none of the three is available, which is the one case
    /// where the profile step still has to ask.
    func adoptAppleIdentity(fullName: PersonNameComponents?, email: String?) async -> String {
        let stored = (try? await getCurrentUserProfile())?
            .name
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, !stored.isEmpty {
            authLogger.info("Apple identity: keeping the name already on the profile")
            return stored
        }

        if let fullName {
            let formatted = PersonNameComponentsFormatter
                .localizedString(from: fullName, style: .default, options: [])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !formatted.isEmpty {
                await persistAppleName(formatted)
                return formatted
            }
        }

        // No name from Apple: either a repeat sign-in, or the user chose to hide
        // it. Fall back to the email so the field is never empty and the button
        // is never blocked.
        let sessionEmail = (try? await client.auth.session)?.user.email
        let fallback = (email ?? sessionEmail)
            .flatMap { $0.split(separator: "@").first }
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        authLogger.info("Apple identity: no name supplied, prefilling from email (empty: \(fallback.isEmpty))")
        return fallback
    }

    /// Writes just the name onto the caller's row, creating the row when Apple
    /// sign-in happens before the profile step. Upsert rather than insert because
    /// a row may already exist from an earlier sign-in.
    private func persistAppleName(_ name: String) async {
        guard let session = try? await client.auth.session else { return }
        do {
            // Update then insert, for the same reason as createOrUpdateProfile:
            // user_id has no unique constraint, so ON CONFLICT is unavailable.
            // Name-only, so a position or avatar already on the row survives.
            let touched: [UserIdRow] = try await client
                .from("users")
                .update(AppleNameUpdate(name: name))
                .eq("user_id", value: session.user.id)
                .select("user_id")
                .execute()
                .value
            if touched.isEmpty {
                try await client
                    .from("users")
                    .insert(AppleNamePayload(userId: session.user.id, name: name))
                    .execute()
            }
            authLogger.info("Apple identity: persisted the name Apple supplied (inserted: \(touched.isEmpty))")
        } catch {
            // Non-fatal — the caller still prefills from the returned value, so
            // the user is not blocked. Logged loudly because a silent failure
            // here means Apple's name is gone by the next sign-in.
            authLogger.error("Apple identity: failed to persist the name: \(error.localizedDescription)")
        }
    }

    // Verify OTP and establish session. Returns true if new user (no row in users table).
    func verifyOTP(email: String, token: String) async throws -> Bool {
        do {
            try await client.auth.verifyOTP(email: email, token: token, type: .email)
            let isNew = await isNewUserFromUsersTable()
            authLogger.info("API verifyOTP succeeded (isNewUser: \(isNew))")
            return isNew
        } catch {
            authLogger.error("API verifyOTP failed: \(error.localizedDescription)")
            if let e = error as? URLError { authLogger.error("URLError: \(String(describing: e))") }
            throw error
        }
    }

    /// New user = no row in public.users for the current auth user (user_id matches auth id).
    private func isNewUserFromUsersTable() async -> Bool {
        guard let session = try? await client.auth.session else { return true }
        let userId = session.user.id
        do {
            struct UserRow: Decodable { let userId: UUID; enum CodingKeys: String, CodingKey { case userId = "user_id" } }
            let rows: [UserRow] = try await client
                .from("users")
                .select("user_id")
                .eq("user_id", value: userId)
                .limit(1)
                .execute()
                .value
            let hasUser = !rows.isEmpty
            authLogger.info("API users table check: hasRow=\(hasUser)")
            return !hasUser
        } catch {
            authLogger.error("API users table check failed: \(error.localizedDescription), treating as new user")
            return true
        }
    }
}
