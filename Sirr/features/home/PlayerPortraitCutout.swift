import UIKit
import Vision
import CoreImage

/// Lifts the player off the OpenAI studio background so he sits on the card's
/// own design, as a transparent PNG would. Runs on the phone: free, and works
/// whatever background the model returns.
enum PlayerPortraitCutout {
    enum Failure: Error { case noPerson }

    nonisolated static func cutout(_ image: UIImage) throws -> UIImage {
        guard let cgImage = image.cgImage else { throw Failure.noPerson }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw Failure.noPerson
        }
        // Not cropped: the image keeps its size, so the face framing that runs
        // next measures the same picture OpenAI returned.
        let masked = try observation.generateMaskedImage(
            ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false)
        let ciImage = CIImage(cvPixelBuffer: masked)
        guard let output = CIContext().createCGImage(ciImage, from: ciImage.extent) else {
            throw Failure.noPerson
        }
        return UIImage(cgImage: output, scale: image.scale, orientation: .up)
    }
}
