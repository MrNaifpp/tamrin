import UIKit
import CryptoKit

/// Teammates' published cards, kept on disk. URLCache drops responses this
/// size, so without it every sheet opening would download the card again.
/// The URL's version stamp changes when the card does, so a hit is never stale.
enum RemoteCardImage {
    private static var memory: [URL: UIImage] = [:]

    static func image(for url: URL) async -> UIImage? {
        if let hit = memory[url] { return hit }
        let file = cacheFile(for: url)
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

    private static func cacheFile(for url: URL) -> URL? {
        guard let folder = try? FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PlayerCards", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name).appendingPathExtension("png")
    }
}
