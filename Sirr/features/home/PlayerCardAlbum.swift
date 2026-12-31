import SwiftUI
import UIKit
import Observation

/// How far the player moved his portrait from where it was placed for him,
/// counted in clicks. Whole clicks and not fractions: what the finger felt is
/// exactly what is kept, and «back to where it was» is a place, not a guess.
nonisolated struct PlayerCardFraming: Codable, Equatable {
    var column = 0
    var row = 0
    var zoom = 0

    static let home = PlayerCardFraming()
    static let columns = 6
    static let rows = 5
    static let zooms = 6

    var scale: CGFloat { pow(1.07, CGFloat(zoom)) }
    var isCentered: Bool { column == 0 && row == 0 }
}

/// One portrait made for the player. The picture is kept beside it as it came
/// back, cut out and unplaced, so it can be placed again at any time.
nonisolated struct PlayerCardShot: Codable, Identifiable, Equatable {
    let id: UUID
    let madeAt: Date
    /// Where it was put on the card for him.
    var base: PlayerPortraitLayout.Placement
    /// How far one click moves it, as a share of the card.
    var step: CGFloat
    var framing = PlayerCardFraming.home

    var placement: PlayerPortraitLayout.Placement {
        var placement = base
        placement.horizontal = CGFloat(framing.column) * step
        placement.vertical = CGFloat(framing.row) * step
        placement.zoom = framing.scale
        return placement
    }
}

/// A portrait worked out off the main thread and ready to join the album.
nonisolated struct PlayerCardShotDraft: Sendable {
    let image: UIImage
    let base: PlayerPortraitLayout.Placement
    let step: CGFloat
    let png: Data
    /// The same portrait as a profile picture, from before it was cut out.
    let photo: Data?

    /// A generated portrait: lifted off its studio background, then placed by
    /// the face.
    static func generated(_ data: Data) async -> PlayerCardShotDraft? {
        await Task.detached(priority: .userInitiated) {
            guard let generated = UIImage(data: data) else { return nil }
            let cut = (try? PlayerPortraitCutout.cutout(generated)) ?? generated
            guard let png = cut.pngData() else { return nil }
            let found = (try? PlayerPortraitLayout.detect(in: cut)) ?? nil
            var base = found ?? PlayerPortraitLayout.centered(cut)
            base.anchor = PlayerPortraitLayout.faceCenter
            // With no face to go by it may start well off, so a click covers
            // more ground.
            return PlayerCardShotDraft(image: cut, base: base, step: found == nil ? 0.05 : 0.03, png: png,
                                       photo: PlayerPortraitLayout.profilePhoto(of: generated))
        }.value
    }

    /// A finished card portrait, already placed on the whole canvas. All there
    /// is of a card saved before the portraits themselves were kept.
    static func canvas(_ image: UIImage) async -> PlayerCardShotDraft? {
        await Task.detached(priority: .userInitiated) {
            guard let png = image.pngData() else { return nil }
            return PlayerCardShotDraft(
                image: image,
                base: .init(rect: CGRect(x: 0, y: 0, width: 1, height: 1), anchor: PlayerPortraitLayout.faceCenter),
                step: 0.03, png: png, photo: PlayerPortraitLayout.profilePhoto(of: image))
        }.value
    }
}

/// Every portrait the player has made, and which one his card wears. Nothing
/// here is thrown away: making another never costs him the ones before it, and
/// a saved card can be opened again and only moved.
///
/// Changes stay in memory until `commit`. A new portrait is the exception and
/// is written the moment it arrives, because it cost him a try.
@MainActor @Observable
final class PlayerCardAlbum {
    private(set) var shots: [PlayerCardShot] = []
    private(set) var selectedID: UUID?
    private(set) var savedID: UUID?
    private var images: [UUID: UIImage] = [:]
    private var headshots: [UUID: UIImage] = [:]
    @ObservationIgnored private var saved: [PlayerCardShot] = []
    @ObservationIgnored private var user: UUID?

    private nonisolated struct Index: Codable {
        var shots: [PlayerCardShot]
        var savedID: UUID?
    }

    var selected: PlayerCardShot? { shots.first { $0.id == selectedID } }
    var image: UIImage? { selectedID.flatMap { images[$0] } }
    func headshot(_ id: UUID) -> UIImage? { headshots[id] }
    func contains(_ id: UUID) -> Bool { shots.contains { $0.id == id } }

    var framing: PlayerCardFraming {
        get { selected?.framing ?? .home }
        set {
            guard let index = shots.firstIndex(where: { $0.id == selectedID }),
                  shots[index].framing != newValue else { return }
            shots[index].framing = newValue
        }
    }

    /// True when closing now would lose something he did.
    var hasChanges: Bool {
        guard let selected else { return false }
        return selectedID != savedID || saved.first { $0.id == selectedID }?.framing != selected.framing
    }

    /// Reads what is on the phone. Opens on the portrait his card wears.
    func open(for user: UUID) {
        guard self.user != user else { return }
        self.user = user
        guard let index = Self.index(user) else { return }
        for shot in index.shots {
            guard let image = UIImage(contentsOfFile: Self.file(shot.id, user).path) else { continue }
            shots.append(shot)
            images[shot.id] = image
            headshots[shot.id] = PlayerPortraitLayout.headshot(image, placement: shot.base)
        }
        saved = shots
        savedID = index.savedID.flatMap { contains($0) ? $0 : nil }
        selectedID = savedID ?? shots.last?.id
    }

    /// Keeps a portrait. `wearing` marks it as the one already on his card.
    func add(_ draft: PlayerCardShotDraft, id: UUID, madeAt: Date, select: Bool, wearing: Bool = false) throws {
        guard let user, !contains(id) else { return }
        try FileManager.default.createDirectory(at: Self.folder(user), withIntermediateDirectories: true)
        try draft.png.write(to: Self.file(id, user), options: [.atomic, .completeFileProtection])
        if let photo = draft.photo { Self.keep(photo, for: id, user: user) }
        let shot = PlayerCardShot(id: id, madeAt: madeAt, base: draft.base, step: draft.step)
        images[id] = draft.image
        headshots[id] = PlayerPortraitLayout.headshot(draft.image, placement: draft.base)
        shots = (shots + [shot]).sorted { $0.madeAt < $1.madeAt }
        saved = (saved + [shot]).sorted { $0.madeAt < $1.madeAt }
        if wearing { savedID = id }
        if select || selectedID == nil { selectedID = id }
        try write()
    }

    func select(_ id: UUID) {
        guard contains(id) else { return }
        selectedID = id
    }

    func render(width: CGFloat = PlayerPortraitLayout.size.width) -> UIImage? {
        guard let selected, let image else { return nil }
        return PlayerPortraitLayout.render(image, placement: selected.placement, width: width)
    }

    /// Makes the portrait on screen the one his card wears.
    func commit() throws {
        let before = (saved, savedID)
        saved = shots
        savedID = selectedID
        do { try write() } catch {
            (saved, savedID) = before
            throw error
        }
    }

    /// The portrait his saved card wears, and the profile picture that goes
    /// with it. A portrait made before those were kept has none.
    static func worn(by user: UUID) -> (id: UUID, photo: Data?)? {
        guard let id = index(user)?.savedID else { return nil }
        return (id, try? Data(contentsOf: photoFile(id, user)))
    }

    static func keep(_ photo: Data, for id: UUID, user: UUID) {
        try? photo.write(to: photoFile(id, user), options: [.atomic, .completeFileProtection])
    }

    /// Everything kept on this phone for an account that was deleted.
    static func erase(for user: UUID) {
        try? FileManager.default.removeItem(at: folder(user))
    }

    private func write() throws {
        guard let user else { return }
        try JSONEncoder().encode(Index(shots: saved, savedID: savedID))
            .write(to: Self.folder(user).appendingPathComponent("index.json"),
                   options: [.atomic, .completeFileProtection])
    }

    private static func index(_ user: UUID) -> Index? {
        (try? Data(contentsOf: folder(user).appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
    }

    private static func folder(_ user: UUID) -> URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("PlayerCardShots", isDirectory: true)
            .appendingPathComponent(user.uuidString, isDirectory: true)
    }

    private static func file(_ id: UUID, _ user: UUID) -> URL {
        folder(user).appendingPathComponent(id.uuidString).appendingPathExtension("png")
    }

    private static func photoFile(_ id: UUID, _ user: UUID) -> URL {
        folder(user).appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
    }
}
