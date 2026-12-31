import UIKit
import Vision

/// The saved portrait uses the card's complete 8:11 canvas, never an implicit crop.
nonisolated enum PlayerPortraitLayout {
    static let size = CGSize(width: 1600, height: 2200)

    nonisolated struct Placement: Equatable, Codable {
        var rect: CGRect
        var zoom: CGFloat = 1
        var horizontal: CGFloat = 0
        var vertical: CGFloat = 0
        /// The canvas point that stays put while the size changes. The middle
        /// of the picture when nil; the face on a card, so making the player
        /// larger never pushes his head off it.
        var anchor: CGPoint? = nil

        var adjustedRect: CGRect {
            let still = anchor ?? CGPoint(x: rect.midX, y: rect.midY)
            return CGRect(x: still.x + (rect.minX - still.x) * zoom + horizontal,
                          y: still.y + (rect.minY - still.y) * zoom + vertical,
                          width: rect.width * zoom, height: rect.height * zoom)
        }
    }

    /// Where `alignedRect` puts the middle of the face.
    static let faceCenter = CGPoint(x: 0.5, y: 0.39)

    /// Vision coordinates are bottom-up; the rendering canvas is top-down.
    static func alignedRect(imageSize: CGSize, face: CGRect) -> CGRect {
        let faceHeight = face.height * imageSize.height
        let scale = size.height * 0.22 / faceHeight
        let width = imageSize.width * scale / size.width
        let height = imageSize.height * scale / size.height
        return CGRect(x: 0.5 - face.midX * width,
                      y: 0.50 - (1 - face.minY) * height,
                      width: width, height: height)
    }

    static func detect(in image: UIImage) throws -> Placement? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNDetectFaceRectanglesRequest()
        #if targetEnvironment(simulator)
        request.usesCPUOnly = true
        #endif
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        // Ambiguous group photos require manual placement instead of choosing a player.
        guard let faces = request.results, faces.count == 1, let face = faces.first,
              face.confidence >= 0.7, face.boundingBox.height > 0 else { return nil }
        return Placement(rect: alignedRect(imageSize: image.size, face: face.boundingBox))
    }

    static func centered(_ image: UIImage) -> Placement {
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let width = image.size.width * scale / size.width
        let height = image.size.height * scale / size.height
        return Placement(rect: CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height))
    }

    static func render(_ image: UIImage, placement: Placement, width: CGFloat = size.width) -> UIImage {
        let canvas = CGSize(width: width, height: width * size.height / size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            let rect = placement.adjustedRect
            image.draw(in: CGRect(x: rect.minX * canvas.width, y: rect.minY * canvas.height,
                                  width: rect.width * canvas.width, height: rect.height * canvas.height))
        }
    }

    /// A square around the face, on the card's own ground: the portrait at the
    /// size of a button, where a whole card would be too small to tell apart.
    static func headshot(_ image: UIImage, placement: Placement, side: CGFloat = 180) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor(white: 0.96, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            // The face box is 22% of the canvas high; twice that leaves room
            // for the hair above it and the collar below.
            let scale = side / (size.height * 0.44)
            let rect = placement.adjustedRect
            let origin = CGPoint(x: faceCenter.x * size.width - side / scale / 2,
                                 y: faceCenter.y * size.height - side / scale / 2)
            image.draw(in: CGRect(x: (rect.minX * size.width - origin.x) * scale,
                                  y: (rect.minY * size.height - origin.y) * scale,
                                  width: rect.width * size.width * scale,
                                  height: rect.height * size.height * scale))
        }
    }

    /// His portrait as a profile picture: a square with his face in the middle,
    /// at the size the app's avatars are kept in. Meant for the portrait as it
    /// came back, whose own studio is then behind him. One already cut out gets
    /// a ground like that studio's.
    static func profilePhoto(of image: UIImage) -> Data? {
        let placement = ((try? detect(in: image)) ?? nil) ?? centered(image)
        let picture = CGRect(x: placement.rect.minX * size.width, y: placement.rect.minY * size.height,
                             width: placement.rect.width * size.width, height: placement.rect.height * size.height)
        // The face box is 22% of the canvas high. This much more takes in the
        // hair above it and the collar below. The square never leaves the
        // picture: past its edge there is no studio to show.
        let reach = min(size.height * 0.22 * 2.3, picture.width, picture.height)
        let corner = CGPoint(
            x: min(max(faceCenter.x * size.width - reach / 2, picture.minX), picture.maxX - reach),
            y: min(max(faceCenter.y * size.height - reach / 2, picture.minY), picture.maxY - reach))
        let side = CGFloat(AvatarImage.maxPixelSize)
        let scale = side / reach
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            .jpegData(withCompressionQuality: AvatarImage.compressionQuality) { renderer in
                let ctx = renderer.cgContext
                let light = [UIColor(white: 0.97, alpha: 1).cgColor, UIColor(white: 0.84, alpha: 1).cgColor]
                if let studio = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: light as CFArray,
                                           locations: [0, 1]) {
                    let behindHim = CGPoint(x: side / 2, y: side * 0.42)
                    ctx.drawRadialGradient(studio, startCenter: behindHim, startRadius: 0,
                                           endCenter: behindHim, endRadius: side * 0.75, options: .drawsAfterEndLocation)
                }
                ctx.interpolationQuality = .high
                image.draw(in: CGRect(x: (picture.minX - corner.x) * scale, y: (picture.minY - corner.y) * scale,
                                      width: picture.width * scale, height: picture.height * scale))
            }
    }

    /// Preserve the position of portraits saved before full-canvas framing existed.
    @MainActor static func migrateLegacy(_ image: UIImage) -> UIImage {
        let card = PlayerCardView.designSize
        let scale = max(278 / image.size.width, 372 / image.size.height)
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.scaleBy(x: size.width / card.width, y: size.height / card.height)
            ctx.clip(to: CGRect(x: 42, y: 48, width: 278, height: 372))
            image.draw(in: CGRect(x: 42 + (278 - drawn.width) / 2,
                                  y: 48 + (372 - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }
    }
}
