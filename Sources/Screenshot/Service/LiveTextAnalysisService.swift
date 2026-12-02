import AppKit
import CoreGraphics
import ImageIO
import VisionKit

/// On-device Live Text analysis for pinned images and screenshot selections.
///
/// Analysis is always user-initiated and happens at most once per image: there
/// is no timer, no periodic refresh and no analysis at view creation time.
/// Callers cache the result and drop it when the underlying image changes.
final class LiveTextAnalysisService: @unchecked Sendable {
    static let shared = LiveTextAnalysisService()

    private let analyzer = ImageAnalyzer()
    private let configuration: ImageAnalyzer.Configuration

    private init() {
        var configuration = ImageAnalyzer.Configuration([.text])
        // The app is used with Simplified Chinese and English content; spelling
        // out the locales keeps the model from guessing on mixed screenshots.
        configuration.locales = ["zh-Hans", "en-US"]
        self.configuration = configuration
    }

    /// Live Text needs a supported GPU/Neural Engine. When false every text
    /// entry point stays disabled instead of failing silently.
    var isSupported: Bool {
        ImageAnalyzer.isSupported
    }

    var supportedLanguages: [String] {
        ImageAnalyzer.supportedTextRecognitionLanguages
    }

    /// Returns nil when the platform cannot analyse the image or the request
    /// fails. Never retries on its own.
    func analyze(_ image: CGImage) async -> ImageAnalysis? {
        guard isSupported else { return nil }
        do {
            return try await analyzer.analyze(
                image,
                orientation: .up,
                configuration: configuration
            )
        } catch {
            return nil
        }
    }
}
