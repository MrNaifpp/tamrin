import Foundation

/// Saving where I am from. The man-of-the-match walkout reads the server's
/// copy, so a place that only reached this phone shows on the profile and
/// never in the video. An edit is therefore marked as waiting until the
/// server has it, and sent again on the next load or refresh.
extension HomeStore {
    /// What to do with the place kept on this phone once my row has been read.
    enum HometownSync: Equatable { case upload, adopt(Hometown?) }

    /// `owner` is the account the kept place belongs to; nil on a phone that
    /// saved it before owners were recorded. Back then a failed save left no
    /// trace, so a kept place the server lacks is one that never arrived.
    nonisolated static func hometownSync(server: Hometown?, kept: Hometown?, owner: UUID?,
                                         isWaiting: Bool, user: UUID) -> HometownSync {
        if isWaiting, owner == user { return .upload }
        if server == nil, kept != nil, owner == nil { return .upload }
        return .adopt(server)
    }

    func saveHometown(_ place: Hometown?) {
        guard place != hometown else { return }
        hometown = place
        Self.cachedHometown = place
        guard !isPreview else { return }
        Self.hometownIsWaiting = true
        // Without a known account the next profile load claims and sends it.
        Self.hometownOwner = currentUserID
        Task { await uploadHometown() }
    }

    func reconcileHometown(server: Hometown?, user: UUID) async {
        switch Self.hometownSync(server: server, kept: Self.cachedHometown, owner: Self.hometownOwner,
                                 isWaiting: Self.hometownIsWaiting, user: user) {
        case .upload:
            Self.hometownOwner = user
            Self.hometownIsWaiting = true
            await uploadHometown()
        case .adopt(let place):
            hometown = place
            Self.cachedHometown = place
            Self.hometownOwner = user
            Self.hometownIsWaiting = false
        }
    }

    /// Sends the kept place if the server is still missing it.
    func uploadHometown() async {
        guard !isPreview, Self.hometownIsWaiting,
              let user = currentUserID, Self.hometownOwner == user else { return }
        let place = Self.cachedHometown
        do {
            try await AuthService.shared.updateHometown(place)
            // Edited again while this was on its way: that edit still waits.
            if Self.cachedHometown == place { Self.hometownIsWaiting = false }
        } catch {
            // Still waiting; AuthService has logged why.
        }
    }

    // MARK: On this phone

    private static let hometownKey = "profile.hometown"
    private static let hometownOwnerKey = "profile.hometown.owner"
    private static let hometownWaitingKey = "profile.hometown.waiting"

    static var cachedHometown: Hometown? {
        get { UserDefaults.standard.data(forKey: hometownKey).flatMap { try? JSONDecoder().decode(Hometown.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: hometownKey) }
    }
    private static var hometownOwner: UUID? {
        get { UserDefaults.standard.string(forKey: hometownOwnerKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: hometownOwnerKey) }
    }
    private static var hometownIsWaiting: Bool {
        get { UserDefaults.standard.bool(forKey: hometownWaitingKey) }
        set { UserDefaults.standard.set(newValue, forKey: hometownWaitingKey) }
    }
}
