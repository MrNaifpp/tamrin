import UIKit

/// A profile with no picture of its own wears the one its card was made from:
/// the studio portrait before he was cut out of it, his face in the middle.
///
/// From then on it is a profile picture like any other. Teammates see it in
/// every list, and he can put another in its place or remove it. Once removed
/// it does not come back by itself; the menu on the picture offers it again.
extension HomeStore {
    /// The rule. `fromCard` is whether the picture he has is an earlier card's:
    /// that one follows the card, and one he chose himself is never touched.
    nonisolated static func takesCardPhoto(hasPhoto: Bool, fromCard: Bool, turnedDown: Bool) -> Bool {
        hasPhoto ? fromCard : !turnedDown
    }

    private var hasPhoto: Bool { avatarData != nil || avatarUrl != nil }
    private var takesCardPhoto: Bool {
        Self.takesCardPhoto(hasPhoto: hasPhoto, fromCard: wearsCardPhoto, turnedDown: turnedDownCardPhoto)
    }

    /// Makes the picture his card offers, for the profile page to show. Once
    /// made it is kept until the card changes.
    func loadCardPhoto() async {
        guard cardPhoto == nil, let user = currentUserID else { return }
        let made = await CardPhoto.make(for: user, isPublished: hasPublishedCard)
        guard cardPhoto == nil, currentUserID == user else { return }
        cardPhoto = made
    }

    /// Gives a profile with no picture the card's. For cards saved before
    /// profiles took their pictures, and for a save that did not get through.
    func fillEmptyPhoto() async {
        // Without his row there is no telling «none» from «not read yet».
        guard hasReadProfile else { return }
        await clearMissingPhoto()
        guard !hasPhoto, takesCardPhoto else { return }
        await loadCardPhoto()
        guard let cardPhoto, !hasPhoto, takesCardPhoto else { return }
        putUp(cardPhoto)
    }

    /// Removing a picture used to delete its file and leave its address in his
    /// row. That is a profile with no picture, though it does not say so.
    private func clearMissingPhoto() async {
        guard avatarData == nil, let address = avatarUrl, let user = currentUserID,
              await AuthService.shared.isAvatarMissing(address),
              avatarData == nil, avatarUrl == address, currentUserID == user else { return }
        (avatarUrl, wearsCardPhoto) = (nil, false)
        rememberTurnedDown(Self.keptTurnedDown(user) || AuthService.shared.turnedDownCardPhoto, user: user)
        writeProfile { try? await AuthService.shared.clearAvatar(address) }
    }

    /// The card was saved, perhaps with another portrait on it.
    func cardWasSaved() {
        Task {
            guard let user = currentUserID,
                  let made = await CardPhoto.make(for: user, isPublished: hasPublishedCard),
                  currentUserID == user else { return }
            cardPhoto = made
            if takesCardPhoto, made != avatarData { putUp(made) }
        }
    }

    /// What his row says about the picture, once it has been read.
    func readPhoto(from row: UserRecord) {
        avatarUrl = row.avatarUrl
        hasPublishedCard = row.playerCardUrl != nil
        wearsCardPhoto = CardPhoto.isWorn(row.avatarUrl)
        // Wearing it means he took it again, here or on another phone.
        rememberTurnedDown(!wearsCardPhoto && (Self.keptTurnedDown(row.userId) || AuthService.shared.turnedDownCardPhoto),
                           user: row.userId)
    }

    // MARK: Whether he turned it down

    func rememberTurnedDown(_ value: Bool, user: UUID) {
        turnedDownCardPhoto = value
        UserDefaults.standard.set(value ? true : nil, forKey: Self.turnedDownKey(user))
    }

    static func keptTurnedDown(_ user: UUID) -> Bool { UserDefaults.standard.bool(forKey: turnedDownKey(user)) }
    private static func turnedDownKey(_ user: UUID) -> String { "profile.cardPhoto.off.\(user.uuidString)" }

    // MARK: Sending it

    /// Uploads the card's picture, then shows it. In that order because nobody
    /// asked for it: he should never see one his teammates do not.
    private func putUp(_ photo: Data) {
        #if DEBUG
        if currentUserID == HomeDebugMemberFixture.memberFallbackID {
            (avatarData, wearsCardPhoto) = (photo, true)
            return
        }
        #endif
        writeProfile { [self] in
            guard let user = currentUserID, takesCardPhoto,
                  let row = try? await AuthService.shared.getCurrentUserProfile(), takesCardPhoto else { return }
            // Every picture of his is the one file, so one he put up from
            // another phone since would be lost under this.
            if row.avatarUrl != avatarUrl {
                avatarData = nil
                readPhoto(from: row)
                guard takesCardPhoto else { return }
            }
            let before = (avatarData, avatarUrl)
            guard let url = await AuthService.shared.uploadAvatar(userId: user, imageData: photo, fromCard: true),
                  (try? await AuthService.shared.updateAvatar(url)) != nil else { return }
            // Changed by hand while this was on its way: that edit is written
            // after this one, and it is what he should see.
            guard currentUserID == user, takesCardPhoto, avatarData == before.0, avatarUrl == before.1 else { return }
            (avatarData, avatarUrl, wearsCardPhoto) = (photo, url, true)
        }
    }

    /// One write to the profile at a time, in the order they were made. A
    /// picture put up by itself must never land on top of one he just chose.
    func writeProfile(_ write: @escaping () async -> Void) {
        let before = profileWrites
        profileWrites = Task {
            await before?.value
            await write()
        }
    }
}

/// The picture a player's card lends his profile.
@MainActor
enum CardPhoto {
    /// On the address of a profile picture that came from the card. The server
    /// ignores it; it is how any phone of his knows the picture follows the card.
    static let mark = "from=card"
    static func isWorn(_ url: String?) -> Bool { url?.contains(mark) == true }

    /// Nil when he has no card.
    static func make(for user: UUID, isPublished: Bool) async -> Data? {
        let service = PlayerPortraits.service(for: user)
        if let worn = PlayerCardAlbum.worn(by: user) {
            if let photo = worn.photo { return photo }
            // A portrait made before its picture was kept with it. The server
            // still has it as it came back.
            if let job = (try? await service.keptResults(userId: user))?.first(where: { $0.id == worn.id }),
               let data = try? await service.result(job), let photo = await crop(UIImage(data: data)) {
                PlayerCardAlbum.keep(photo, for: worn.id, user: user)
                return photo
            }
        }
        // A card older than that: he is all that is left of its portrait.
        if let card = PlayerCardLibrary.shared.portrait(for: user) { return await crop(card) }
        guard isPublished, let data = try? await service.publishedCard(userId: user) else { return nil }
        return await crop(UIImage(data: data))
    }

    private static func crop(_ image: UIImage?) async -> Data? {
        guard let image else { return nil }
        return await Task.detached(priority: .userInitiated) { PlayerPortraitLayout.profilePhoto(of: image) }.value
    }
}

#if DEBUG
extension HomeDebugMemberFixture {
    /// A picture he chose himself in the trial, where no server keeps it.
    static var keptPhoto: Data? {
        get { UserDefaults.standard.data(forKey: "demo.profilePhoto") }
        set { UserDefaults.standard.set(newValue, forKey: "demo.profilePhoto") }
    }
}

extension HomeStore {
    /// Stands in for reading the row of the trial's own user.
    func restoreDemoPhoto() {
        guard !hasReadProfile, let user = currentUserID, user == HomeDebugMemberFixture.memberFallbackID else { return }
        _ = PlayerPortraits.service(for: user) // `-demoPortraitReset` clears what is read here.
        avatarData = HomeDebugMemberFixture.keptPhoto
        turnedDownCardPhoto = Self.keptTurnedDown(user)
        hasReadProfile = true
    }

    /// A profile with no picture, that has turned nothing down.
    static func forgetDemoPhoto() {
        HomeDebugMemberFixture.keptPhoto = nil
        UserDefaults.standard.removeObject(forKey: turnedDownKey(HomeDebugMemberFixture.memberFallbackID))
    }

    /// Part of `checkCommunityScenarios`.
    static func checkCardPhoto(_ check: (Bool, String) throws -> Void) throws {
        try check(takesCardPhoto(hasPhoto: false, fromCard: false, turnedDown: false),
                  "a profile with no picture takes the card's")
        try check(!takesCardPhoto(hasPhoto: false, fromCard: false, turnedDown: true),
                  "the card's picture does not come back once he removes it")
        try check(!takesCardPhoto(hasPhoto: true, fromCard: false, turnedDown: false),
                  "a card never replaces a picture he chose himself")
        try check(takesCardPhoto(hasPhoto: true, fromCard: true, turnedDown: false),
                  "the card's picture follows the card")
        // Three portraits already cut out of their studio, and one still in it.
        let faces = ["MatchAwardDemoAhmed", "MatchAwardDemoLoai", "MatchAwardDemoMorad", "PlayerPhotoExample"].map { name -> CGPoint? in
            guard let portrait = UIImage(named: name),
                  let photo = PlayerPortraitLayout.profilePhoto(of: portrait).flatMap(UIImage.init(data:)),
                  photo.size.width == photo.size.height,
                  let found = (try? PlayerPortraitLayout.detect(in: photo)) ?? nil else { return nil }
            let center = PlayerPortraitLayout.faceCenter
            return CGPoint(x: (center.x - found.rect.minX) / found.rect.width,
                           y: (center.y - found.rect.minY) / found.rect.height)
        }
        try check(faces.allSatisfy { face in
            face.map { abs($0.x - 0.5) < 0.05 && abs($0.y - 0.5) < 0.05 } ?? false
        }, "the card's picture is a square with his face in the middle")
    }
}
#endif
