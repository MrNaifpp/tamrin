//
//  JoinRequests.swift
//  Sirr
//
//  Who may join a group, and the people waiting on its admin. This is about
//  membership of the group, not a seat in one session: an accepted person
//  becomes a member and registers himself like everyone else. The seat side
//  lives in RegistrationSettings.swift and is deliberately not reused here:
//  it is keyed by a session and knows about guests.
//

import Foundation

/// One switch per group, stored on the workspace.
enum GroupJoinPolicy: String, Codable, Hashable {
    /// Anyone holding the invite link becomes a member at once.
    case open
    /// The link sends a request, and the admin lets the person in or not.
    case approval
}

/// Someone who opened the invite link of a group that asks for approval.
/// Not a member yet, so nothing here can be rated or opened as a player.
struct FeedJoinRequest: Identifiable, Hashable {
    let id: UUID
    let userId: UUID
    let name: String
    var avatarUrl: String? = nil
    /// Carried so the member row has it the moment the admin accepts.
    var position: String = ""
}

/// What using an invite code led to.
enum JoinWorkspaceOutcome: Equatable {
    case joined(UUID)
    /// The group asks for approval, and the request is with its admin now.
    case requested
    /// The admin already said no to this person. Asking again is closed.
    case declined
}

/// My own request, as the invite preview reports it.
enum MyJoinRequestStatus: String {
    case pending
    case declined
}

/// The server's answer to the admin's accept or reject.
enum JoinRequestResponse: String {
    case accepted
    case declined
    /// Already answered on another device, withdrawn, or let in by a switch
    /// back to open. Not a failure: the list just needs reading again.
    case notFound = "not_found"
}
