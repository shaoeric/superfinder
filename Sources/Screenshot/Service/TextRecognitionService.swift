import CoreGraphics
import Foundation
import Vision

/// On-device text recognition for pinned images.
///
/// Runs once per bitmap, on demand, off the main thread. It returns geometry in
/// points so the overlay view can hit test, draw the selection and copy text
/// from exactly the same numbers.
final class TextRecognitionService {
    static let shared = TextRecognitionService()

    private let queue = DispatchQueue(label: "com.shaobt.superfinder.text-recognition", qos: .userInitiated)

    func recognize(_ image: CGImage, pointSize: CGSize) async -> TextSelectionModel? {
        guard pointSize.width > 0, pointSize.height > 0 else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Self.recognizeSync(image, pointSize: pointSize))
            }
        }
    }

    private static func recognizeSync(_ image: CGImage, pointSize: CGSize) -> TextSelectionModel? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observations = request.results, !observations.isEmpty else { return nil }

        var lines: [RecognizedTextLine] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            guard !text.isEmpty else { continue }

            let box = observation.boundingBox
            let rect = CGRect(
                x: box.minX * pointSize.width,
                y: box.minY * pointSize.height,
                width: box.width * pointSize.width,
                height: box.height * pointSize.height
            ).intersection(CGRect(origin: .zero, size: pointSize))
            guard rect.width > 1, rect.height > 1 else { continue }

            let line = RecognizedTextLine(text: text, rect: rect) { index in
                guard index >= 0, index < text.count else { return nil }
                let start = text.index(text.startIndex, offsetBy: index)
                let end = text.index(after: start)
                guard let characterBox = try? candidate.boundingBox(for: start..<end) else { return nil }
                let character = characterBox.boundingBox
                return CGRect(
                    x: character.minX * pointSize.width,
                    y: character.minY * pointSize.height,
                    width: character.width * pointSize.width,
                    height: character.height * pointSize.height
                )
            }
            lines.append(line)
        }
        guard !lines.isEmpty else { return nil }

        // Reading order: top to bottom, then left to right.
        lines.sort { lhs, rhs in
            let tolerance = max(2, lhs.rect.height * 0.4)
            if abs(lhs.rect.maxY - rhs.rect.maxY) > tolerance {
                return lhs.rect.maxY > rhs.rect.maxY
            }
            return lhs.rect.minX < rhs.rect.minX
        }
        return TextSelectionModel(lines: lines)
    }
}
