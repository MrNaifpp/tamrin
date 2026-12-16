//
//  HomeStore+GuestAttribution.swift
//  Sirr
//
//  «سجّله فلان»: the line under a name that says who put this player on the
//  list when it was not himself. One resolver for every place the players of
//  an exercise are read by name (the roster, the reserve list, the lineup
//  list, the player sheet), so no two of them can disagree about a guest.
//

import Foundation

extension HomeStore {
    /// The member who registered this guest, by name.
    ///
    /// A guest carries the account id that registered him. It is resolved
    /// through the member list of the exercise's own group, so every viewer
    /// reads a human name and an opaque UUID never reaches the screen. Not
    /// the selected group: Home spans every group now, and the exercise in
    /// front of you often belongs to another one, where the selected group's
    /// list has never heard of the registrar.
    func registrarName(of member: FeedMember, in occurrence: FeedOccurrence) -> String? {
        guard member.isGuest, !member.isManual, let addedBy = member.addedBy else { return nil }
        let groupID = teamID(for: occurrence) ?? selectedTeamID
        if let registrar = members(for: groupID).first(where: { $0.id == addedBy }) {
            return registrar.displayName
        }
        // My own guest while the member list is still loading: my name is the
        // one name that needs no list.
        guard addedBy == currentUserID else { return nil }
        let ownName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ownName.isEmpty ? nil : ownName
    }

    /// The secondary line of a player's row. Nil for a member holding his own
    /// seat: that is the norm on every list, and the norm carries no mark.
    func registeredByLine(for member: FeedMember, in occurrence: FeedOccurrence) -> String? {
        if member.isManual { return String(localized: "سجّله المشرف") }
        guard member.isGuest, member.addedBy != nil else { return nil }
        if let name = registrarName(of: member, in: occurrence) {
            return String(localized: "سجّله \(name)")
        }
        // The registrar left the group, or its member list did not load.
        // Without a line the row would pass for a member's own seat, so it
        // says the one thing still known. Gated on `addedBy` above because a
        // preview seed row has no account either and is nobody's guest.
        return String(localized: "ضيف")
    }

    /// Fetches the group's member list when this exercise seats a guest whose
    /// registrar cannot be named from what is already in memory.
    ///
    /// Home paints its shelf from one request that brings every roster and no
    /// member list, and the member list was only ever fetched by the group's
    /// details page. So on a real group a guest someone else registered had
    /// no name to show for him until that page happened to be opened first.
    /// The exercise page calls this once its roster is in; an exercise with no
    /// such guest, which is most of them, asks for nothing. A registrar who
    /// really left the group costs this fetch on every visit, and his guest
    /// still reads «ضيف».
    func loadRegistrarNamesIfNeeded(for occurrence: FeedOccurrence) async {
        guard let groupID = teamID(for: occurrence) else { return }
        let hasUnnamedGuest = roster(for: occurrence).contains { member in
            member.isGuest && !member.isManual && member.addedBy != nil
                && registrarName(of: member, in: occurrence) == nil
        }
        guard hasUnnamedGuest else { return }
        // Answers nothing for a preview or a fixture group: those carry their
        // member lists with them.
        await loadGroupDetails(groupID)
    }
}
