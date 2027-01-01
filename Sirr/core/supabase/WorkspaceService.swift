//
//  WorkspaceService.swift
//  Sirr
//
//  Workspaces: private groups that contain events. All calls go through
//  SECURITY DEFINER RPCs that identify the caller via auth.uid().
//

import Supabase
import Foundation
import os

private let wsLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Sirr", category: "WorkspaceService")

/// Row from public.workspaces (as returned by workspace RPCs).
struct WorkspaceRecord: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let ownerId: UUID
    let inviteCode: String?
    let imageUrl: String?
    let symbol: String?
    /// The sport this group plays, as the database stores it. The symbol above
    /// is computed from it. Nil on a server that predates the enum, where the
    /// symbol is still the only answer.
    let sport: String?
    /// The colour picked beside the symbol. Nil on a server that predates it.
    let color: String?
    let memberCount: Int?
    /// 'open' or 'approval'. Nil on a server that predates the switch, where
    /// every group is open.
    var joinPolicy: String? = nil
    /// People waiting on the admin. The server answers 0 to everyone else.
    var pendingJoinRequests: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, symbol, sport, color
        case ownerId = "owner_id"
        case inviteCode = "invite_code"
        case imageUrl = "image_url"
        case memberCount = "member_count"
        case joinPolicy = "join_policy"
        case pendingJoinRequests = "pending_join_requests"
    }

    /// Universal invite link (same domain as event links).
    var inviteURL: URL? {
        guard let inviteCode else { return nil }
        return AppLinks.joinURL(inviteCode)
    }
}

/// Member row from get_workspace RPC.
struct WorkspaceMemberRecord: Codable, Identifiable, Hashable {
    let userId: UUID
    let displayName: String?
    let avatarUrl: String?
    /// Their profile position, misspelled in the schema since the baseline.
    let position: String?
    let isOwner: Bool
    /// The card they published. Nil on a server that predates it.
    var playerCardUrl: String? = nil

    var id: UUID { userId }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case position = "postion"
        case isOwner = "is_owner"
        case playerCardUrl = "player_card_url"
    }
}

/// Payload of get_workspace RPC.
struct WorkspaceDetail: Codable {
    let workspace: WorkspaceRecord
    let members: [WorkspaceMemberRecord]
}

/// Payload of get_workspace_by_invite RPC (join screen preview).
struct WorkspaceInvitePreview: Codable {
    let id: UUID
    let name: String
    let ownerName: String?
    let memberCount: Int
    let isMember: Bool
    /// 'open' or 'approval'. Nil on a server that predates the switch.
    var joinPolicy: String? = nil
    /// 'pending' or 'declined' when I have already asked to join this group.
    var myRequestStatus: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name
        case ownerName = "owner_name"
        case memberCount = "member_count"
        case isMember = "is_member"
        case joinPolicy = "join_policy"
        case myRequestStatus = "my_request_status"
    }

    /// The link leads to a request, not straight into the group.
    var needsApproval: Bool {
        !isMember && joinPolicy == GroupJoinPolicy.approval.rawValue
    }

    var myRequest: MyJoinRequestStatus? {
        isMember ? nil : myRequestStatus.flatMap(MyJoinRequestStatus.init(rawValue:))
    }
}

/// Row of get_workspace_join_requests.
private struct JoinRequestRecord: Decodable {
    let id: UUID
    let userId: UUID
    let displayName: String?
    let avatarUrl: String?
    let playerPosition: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case playerPosition = "player_position"
    }
}

final class WorkspaceService {
    static let shared = WorkspaceService()
    private let client = SupabaseClientManager.shared.client

    /// The sport is what is sent now. The symbol is computed from it on the
    /// server, so sending both would only be two ways of saying one thing.
    func createWorkspace(
        name: String,
        sport: String = "soccer",
        color: String? = nil
    ) async throws -> WorkspaceRecord {
        var params = ["p_name": name, "p_sport": sport]
        if let color {
            params["p_color"] = color
        }
        let response = try await client
            .rpc("create_workspace", params: params)
            .execute()
        let ws = try JSONDecoder().decode(WorkspaceRecord.self, from: response.data)
        wsLogger.info("API createWorkspace succeeded (id: \(ws.id))")
        return ws
    }

    func getMyWorkspaces() async throws -> [WorkspaceRecord] {
        let response = try await client
            .rpc("get_my_workspaces")
            .execute()
        let list = try JSONDecoder().decode([WorkspaceRecord].self, from: response.data)
        wsLogger.info("API getMyWorkspaces succeeded (count: \(list.count))")
        return list
    }

    func getWorkspace(id: UUID) async throws -> WorkspaceDetail {
        do {
            let response = try await client
                .rpc("get_workspace", params: ["p_workspace_id": id.uuidString])
                .execute()
            let detail = try JSONDecoder().decode(WorkspaceDetail.self, from: response.data)
            wsLogger.info("API getWorkspace succeeded (id: \(id), members: \(detail.members.count))")
            return detail
        } catch {
            // The roster is the only thing this call feeds, and HomeStore reads it
            // through `try?`. Without this line a failure here is indistinguishable
            // from a group that genuinely has no members.
            wsLogger.error("API getWorkspace failed (id: \(id)): \(error.localizedDescription)")
            throw error
        }
    }

    func getInvitePreview(code: String) async throws -> WorkspaceInvitePreview {
        #if DEBUG
        // The fixture's own invite codes never reach the server, so both doors
        // (the link screen and the pasted code) can be tried without one.
        if let local = HomeDebugMemberFixture.invitePreview(code: code) { return local }
        #endif
        let response = try await client
            .rpc("get_workspace_by_invite", params: ["p_code": code])
            .execute()
        return try JSONDecoder().decode(WorkspaceInvitePreview.self, from: response.data)
    }

    /// Uses an invite code (idempotent server-side). An open group answers
    /// with its id; one that asks for approval answers that the request is
    /// with the admin, or that he already declined it.
    func joinWorkspace(code: String) async throws -> JoinWorkspaceOutcome {
        #if DEBUG
        if let local = HomeDebugMemberFixture.join(code: code) { return local }
        #endif
        struct JoinResult: Decodable {
            let status: String?
            let workspaceId: UUID?
            enum CodingKeys: String, CodingKey {
                case status
                case workspaceId = "workspace_id"
            }
        }
        let response = try await client
            .rpc("join_workspace", params: ["p_code": code])
            .execute()
        let result = try JSONDecoder().decode(JoinResult.self, from: response.data)
        switch result.status {
        case "requested":
            wsLogger.info("API joinWorkspace asked for approval")
            return .requested
        case "declined":
            return .declined
        default:
            // 'joined', and a server from before the status meant anything.
            guard let id = result.workspaceId else {
                throw DecodingError.dataCorrupted(DecodingError.Context(
                    codingPath: [],
                    debugDescription: "join_workspace answered without a workspace id"
                ))
            }
            wsLogger.info("API joinWorkspace succeeded (id: \(id))")
            return .joined(id)
        }
    }

    // MARK: Join requests

    /// Admin only: who is waiting to be let into the group, oldest first.
    func joinRequests(workspaceId: UUID) async throws -> [FeedJoinRequest] {
        let response = try await client
            .rpc("get_workspace_join_requests", params: ["p_workspace_id": workspaceId.uuidString])
            .execute()
        return try JSONDecoder().decode([JoinRequestRecord].self, from: response.data).map {
            FeedJoinRequest(
                id: $0.id,
                userId: $0.userId,
                name: $0.displayName ?? String(localized: "عضو"),
                avatarUrl: $0.avatarUrl,
                position: $0.playerPosition ?? ""
            )
        }
    }

    func respondJoinRequest(id: UUID, accept: Bool) async throws -> JoinRequestResponse {
        let params: [String: AnyJSON] = [
            "p_request_id": .string(id.uuidString),
            "p_accept": .bool(accept)
        ]
        let response = try await client
            .rpc("respond_workspace_join_request", params: params)
            .execute()
        let status = (try? JSONSerialization.jsonObject(with: response.data) as? [String: Any])?["status"] as? String
        return status.flatMap(JoinRequestResponse.init(rawValue:)) ?? .notFound
    }

    /// Returns the group as saved. Going back to open lets in everyone who
    /// was waiting, which the server does in the same call.
    func setJoinPolicy(workspaceId: UUID, policy: GroupJoinPolicy) async throws -> WorkspaceRecord {
        let params = [
            "p_workspace_id": workspaceId.uuidString,
            "p_policy": policy.rawValue
        ]
        let response = try await client
            .rpc("set_workspace_join_policy", params: params)
            .execute()
        return try JSONDecoder().decode(WorkspaceRecord.self, from: response.data)
    }

    /// Takes back my own request while it is still waiting.
    func withdrawJoinRequest(workspaceId: UUID) async throws {
        #if DEBUG
        if HomeDebugMemberFixture.withdrawJoinRequest(workspaceID: workspaceId) { return }
        #endif
        try await client
            .rpc("withdraw_workspace_join_request", params: ["p_workspace_id": workspaceId.uuidString])
            .execute()
    }

    func leaveWorkspace(id: UUID) async throws {
        try await client
            .rpc("leave_workspace", params: ["p_workspace_id": id.uuidString])
            .execute()
        wsLogger.info("API leaveWorkspace succeeded (id: \(id))")
    }

    func removeMember(workspaceId: UUID, userId: UUID) async throws {
        let params = [
            "p_workspace_id": workspaceId.uuidString,
            "p_member_id": userId.uuidString
        ]
        try await client.rpc("remove_member", params: params).execute()
        wsLogger.info("API removeMember succeeded (workspace: \(workspaceId))")
    }

    func renameWorkspace(
        id: UUID,
        name: String,
        sport: String? = nil
    ) async throws -> WorkspaceRecord {
        var params = ["p_workspace_id": id.uuidString, "p_name": name]
        if let sport {
            params["p_sport"] = sport
        }
        let response = try await client.rpc("update_workspace", params: params).execute()
        return try JSONDecoder().decode(WorkspaceRecord.self, from: response.data)
    }

    func regenerateInviteCode(id: UUID) async throws -> String {
        struct CodeResult: Decodable {
            let inviteCode: String
            enum CodingKeys: String, CodingKey { case inviteCode = "invite_code" }
        }
        let response = try await client
            .rpc("regenerate_invite_code", params: ["p_workspace_id": id.uuidString])
            .execute()
        return try JSONDecoder().decode(CodeResult.self, from: response.data).inviteCode
    }

    func deleteWorkspace(id: UUID) async throws {
        try await client
            .rpc("delete_workspace", params: ["p_workspace_id": id.uuidString])
            .execute()
        wsLogger.info("API deleteWorkspace succeeded (id: \(id))")
    }
}
