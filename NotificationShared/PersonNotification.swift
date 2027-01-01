import CoreText
import ImageIO
import Intents
import UIKit
import UserNotifications

/// A notification about somebody wears his picture, with the app's icon small
/// at its corner, the way Messages shows whoever wrote.
///
/// send-push names him beside `aps` (`person`, apnsPayload in apns.ts) in the
/// pushes somebody is behind: a player who registered, an organizer who
/// confirmed a payment. iOS keeps this look for a message from a person, so
/// that is what the push is handed over as. The sender's name is then its
/// title, and `copy.ts` words those pushes to be read after a name.
///
/// Shared by the notification service, which dresses the real pushes, and the
/// app, where the demo dresses its local ones.
nonisolated enum PersonNotification {
    struct Person: Sendable {
        let id: String
        let name: String
        let picture: URL?
    }

    /// Whoever the push is about. Nil for the ones the app itself sends.
    static func person(in info: [AnyHashable: Any]) -> Person? {
        guard let person = info["person"] as? [String: Any],
              let id = person["id"] as? String, !id.isEmpty,
              let name = (person["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return Person(id: id, name: name, picture: (person["picture"] as? String).flatMap(URL.init(string:)))
    }

    /// The same notification with his picture on it. As it came when nobody is
    /// behind it, or when iOS will not have it: a build signed without
    /// Communication Notifications.
    static func dressed(_ content: UNNotificationContent) async -> UNNotificationContent {
        guard let person = person(in: content.userInfo) else { return content }
        let sender = INPerson(
            personHandle: INPersonHandle(value: person.id, type: .unknown),
            nameComponents: nil,
            displayName: person.name,
            image: await picture(of: person).map(INImage.init(imageData:)),
            contactIdentifier: nil,
            customIdentifier: person.id)
        let message = INSendMessageIntent(
            recipients: nil,
            outgoingMessageType: .outgoingMessageText,
            content: content.body,
            speakableGroupName: nil,
            // One exercise is one conversation, whoever in it is speaking.
            conversationIdentifier: content.userInfo["event_id"] as? String ?? person.id,
            serviceName: nil,
            sender: sender,
            attachments: nil)
        let interaction = INInteraction(intent: message, response: nil)
        interaction.direction = .incoming
        try? await interaction.donate()
        return (try? content.updating(from: message)) ?? content
    }

    // MARK: His picture

    private static let side: CGFloat = 240

    /// His profile picture, or the first letter of his name when he has none
    /// or it does not arrive, which is how the app's own lists show him.
    private static func picture(of person: Person) async -> Data? {
        if let address = person.picture, let photo = await photo(at: address) { return photo }
        return letter(of: person.name)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // iOS gives the service 30 seconds and then shows the push without it.
        configuration.timeoutIntervalForResource = 12
        // A new picture has a new address (AuthService.uploadAvatar), so one
        // already on the phone is still his.
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    private static func photo(at address: URL) async -> Data? {
        // The demo's pictures are files. They have no status to ask for.
        if address.isFileURL { return (try? Data(contentsOf: address)).flatMap(squared) }
        guard let (data, response) = try? await session.data(from: address),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return squared(data)
    }

    /// Cut to the square iOS rounds, and small: the service has little memory
    /// and a picture may be any size. Read at that size, never in full.
    private static func squared(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side * 2
              ] as CFDictionary) else { return nil }
        let scale = side / CGFloat(min(image.width, image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return canvas.jpegData(withCompressionQuality: 0.9) { _ in
            // Behind a picture that is cut out of its ground.
            UIColor(white: 0.9, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: side, height: side))
            UIImage(cgImage: image).draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                                    width: size.width, height: size.height))
        }
    }

    private static func letter(of name: String) -> Data? {
        canvas.pngData { renderer in
            // The grey iOS itself puts behind a name with no picture. It reads
            // on the light banner and on the dark one.
            let greys = [UIColor(red: 0.65, green: 0.67, blue: 0.73, alpha: 1).cgColor,
                         UIColor(red: 0.52, green: 0.54, blue: 0.58, alpha: 1).cgColor]
            if let fill = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: greys as CFArray, locations: nil) {
                renderer.cgContext.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 0, y: side), options: [])
            }
            let letter = NSAttributedString(string: String(name.prefix(1)), attributes: [
                .font: letterFont(size: side * 0.44), .foregroundColor: UIColor.white
            ])
            let size = letter.size()
            letter.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
    }

    private static var canvas: UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
    }

    /// The app's own typeface. The service is a bundle inside the app's
    /// (Sirr.app/PlugIns), so it reads the app's copy rather than carry one.
    private static func letterFont(size: CGFloat) -> UIFont {
        let name = "Thmanyahsans12-Bold"
        if let font = UIFont(name: name, size: size) { return font }
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        CTFontManagerRegisterFontsForURL(app.appendingPathComponent("ThmanyahSans-Bold.ttf") as CFURL, .process, nil)
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: .bold)
    }
}
