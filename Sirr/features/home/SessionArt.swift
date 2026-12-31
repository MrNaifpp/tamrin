//
//  SessionArt.swift
//  Sirr
//
//  The picture each date wears, drawn from its sport's library.
//

import Foundation

/// A date draws its picture at random and keeps it: the same one every time
/// the app opens, and in the archive once it is over. Next week's date of the
/// same exercise is a date of its own, so it draws again.
///
/// The draw comes from the date's id, so teammates see the same picture. It
/// gives way in two cases, as long as the library has another to offer: the
/// exercise's last date wore that picture, or another date on Home wears it.
struct SessionArt {
    struct Seat {
        let id: UUID
        /// The weekly exercise the date belongs to, or the group of a one-off.
        let exercise: UUID
        let start: Date
    }

    private struct Draw: Codable {
        let id: UUID
        let exercise: UUID
        let start: Date
        let picture: String
    }

    private static let key = "session.art"
    /// Over a year of a busy week. An older date goes back to its first draw.
    private static let limit = 300

    private var draws: [UUID: Draw]
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let saved = defaults?.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Draw].self, from: $0) } ?? []
        draws = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    /// The picture a date already has, if its library still holds it.
    func picture(for id: UUID, among pictures: [String]) -> String? {
        guard let picture = draws[id]?.picture, pictures.contains(picture) else { return nil }
        return picture
    }

    /// Draws for every date that has no picture yet. `shelf` is one sport's
    /// dates on Home, nearest first.
    mutating func deal(_ shelf: [Seat], from pictures: [String]) {
        var worn = shelf.map { picture(for: $0.id, among: pictures) }
        guard !pictures.isEmpty, worn.contains(where: { $0 == nil }) else { return }
        for (place, seat) in shelf.enumerated() where worn[place] == nil {
            let last = draws.values
                .filter { $0.exercise == seat.exercise && $0.start < seat.start }
                .max { $0.start < $1.start }?.picture
            let order = Self.order(of: pictures, for: seat.id)
            let fresh = order.filter { $0 != last }
            // How many cards away each picture is already worn. One that no
            // date wears is the farthest of all.
            let choices = (fresh.isEmpty ? order : fresh).map { picture in
                (picture: picture,
                 distance: worn.indices.filter { worn[$0] == picture }
                    .map { abs($0 - place) }.min() ?? .max)
            }
            let farthest = choices.map(\.distance).max()
            guard let picture = choices.first(where: { $0.distance == farthest })?.picture else { continue }
            worn[place] = picture
            draws[seat.id] = Draw(id: seat.id, exercise: seat.exercise, start: seat.start, picture: picture)
        }
        save()
    }

    private func save() {
        guard let defaults else { return }
        let kept = Array(draws.values.sorted { $0.start > $1.start }.prefix(Self.limit))
        guard let data = try? JSONEncoder().encode(kept) else { return }
        // Asked for while a card is being drawn, so it is written right after.
        DispatchQueue.main.async { defaults.set(data, forKey: Self.key) }
    }

    /// The library in the order one id would take it: a shuffle of its own,
    /// the same on every phone and at every launch. A picture added to the
    /// folder changes only the ids that draw it.
    static func order(of pictures: [String], for id: UUID) -> [String] {
        pictures.map { (picture: $0, ticket: ticket($0, id)) }
            .sorted { $0.ticket != $1.ticket ? $0.ticket < $1.ticket : $0.picture < $1.picture }
            .map(\.picture)
    }

    /// FNV-1a over the id and the name, then stirred, because ids and names
    /// that differ in one character must land far apart. Swift's own
    /// `hashValue` is seeded anew at every launch.
    private static func ticket(_ picture: String, _ id: UUID) -> UInt64 {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in withUnsafeBytes(of: id.uuid, { Array($0) }) + Array(picture.utf8) {
            value = (value ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
