import UIKit
import CryptoKit

/// The winner's man-of-the-match image comes back from OpenAI on a studio
/// background, in its own proportions. Each viewer's phone lifts the player
/// out and frames him on the card canvas, a little smaller than a normal card
/// so the raised fist stays inside. Done once per image and kept on disk.
enum AwardPortraitLoader {
    /// Below 1 shrinks the player relative to the usual face framing.
    static let fistRoom: CGFloat = 0.85
    private static var memory: [URL: UIImage] = [:]

    /// Nil on any failure; the caller falls back to the normal card portrait.
    static func portrait(for url: URL) async -> UIImage? {
        if let hit = memory[url] { return hit }
        let file = cacheFile(for: url, in: "AwardPortraits")
        if let file, let data = try? Data(contentsOf: file), let cached = UIImage(data: data) {
            memory[url] = cached
            return cached
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let generated = UIImage(data: data) else { return nil }
        guard let cut = await Task.detached(priority: .userInitiated, operation: {
            try? PlayerPortraitCutout.cutout(generated)
        }).value else { return nil }
        var placement = (try? PlayerPortraitLayout.detect(in: cut)) ?? PlayerPortraitLayout.centered(cut)
        placement.zoom = fistRoom
        let framed = PlayerPortraitLayout.render(cut, placement: placement, width: 800)
        memory[url] = framed
        if let file { try? framed.pngData()?.write(to: file, options: .atomic) }
        return framed
    }

    static func cacheFile(for url: URL, in folder: String) -> URL? {
        guard let base = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(folder, isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return base.appendingPathComponent(name).appendingPathExtension("png")
    }
}

/// Teammates' published cards, kept on disk. URLCache drops responses this
/// size, so without it every sheet opening would download the card again.
/// The URL's version stamp changes when the card does, so a hit is never stale.
enum RemoteCardImage {
    private static var memory: [URL: UIImage] = [:]

    static func image(for url: URL) async -> UIImage? {
        if let hit = memory[url] { return hit }
        let file = AwardPortraitLoader.cacheFile(for: url, in: "PlayerCards")
        if let file, let data = try? Data(contentsOf: file), let cached = UIImage(data: data) {
            memory[url] = cached
            return cached
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return nil }
        memory[url] = image
        if let file { try? data.write(to: file, options: .atomic) }
        return image
    }
}
