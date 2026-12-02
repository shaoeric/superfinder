import AppKit
import VisionKit

/// Thin wrapper around VisionKit's Live Text overlay.
///
/// The system view is final, so it cannot be subclassed for hit testing. The
/// host exists for exactly two jobs:
///
/// 1. pass a mouse event to the system overlay only when the pointer is over
///    recognised text, so dragging the pin, the selection handles and the
///    close button keep working everywhere else;
/// 2. keep the overlay's geometry in sync with the view that displays the
///    bitmap.
final class LiveTextOverlayHost: NSView {
    private var overlay: ImageAnalysisOverlayView!
    private(set) var analysis: ImageAnalysis?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let overlay = ImageAnalysisOverlayView(self)
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true
        addSubview(overlay)
        self.overlay = overlay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        overlay?.frame = bounds
        overlay?.setContentsRectNeedsUpdate()
    }

    // MARK: - Analysis

    func setAnalysis(_ analysis: ImageAnalysis?) {
        self.analysis = analysis
        overlay.analysis = analysis
        overlay.isHidden = analysis == nil
        // Drop any stale selection when the bitmap changes.
        if analysis == nil {
            overlay.resetSelection()
        }
        window?.invalidateCursorRects(for: self)
    }

    var isReady: Bool { overlay.analysis != nil }

    var hasSelection: Bool {
        overlay.analysis != nil && overlay.hasActiveTextSelection
    }

    func clearSelection() {
        overlay.resetSelection()
    }

    /// Point in this view's (unflipped) coordinate space.
    func hasText(at point: CGPoint) -> Bool {
        guard overlay.analysis != nil, !overlay.isHidden else { return false }
        guard bounds.contains(point) else { return false }
        return overlay.hasText(at: point)
    }

    // MARK: - Text

    /// Selected substring; nil on macOS 13, where the system does not expose it.
    func selectedText() -> String? {
        guard hasSelection else { return nil }
        if #available(macOS 14.0, *) {
            let text = overlay.selectedText
            return text.isEmpty ? nil : text
        }
        return nil
    }

    var allText: String? {
        guard let transcript = analysis?.transcript, !transcript.isEmpty else { return nil }
        return transcript
    }

    // MARK: - Hit testing

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard overlay.analysis != nil, !isHidden, let superview else { return nil }
        // Right clicks always belong to the pin's own menu, which is where the
        // copy-text entries live.
        if let event = NSApp.currentEvent,
           event.type == .rightMouseDown || event.type == .rightMouseUp {
            return nil
        }
        let local = convert(point, from: superview)
        guard bounds.contains(local), overlay.hasText(at: local) else { return nil }
        return overlay
    }
}

extension LiveTextOverlayHost: ImageAnalysisOverlayViewDelegate {}
