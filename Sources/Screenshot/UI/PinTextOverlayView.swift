import AppKit

/// Transparent text layer over a pinned bitmap.
///
/// It owns the cursor, the hit testing and the selection highlight, all driven
/// by one `TextSelectionModel`, so the I-beam can never appear somewhere the
/// selection would not work.
final class PinTextOverlayView: NSView {
    private(set) var model: TextSelectionModel?
    private(set) var selection: TextSelectionRange?
    private var dragAnchor: (line: Int, character: Int)?

    /// Points per image point. The model stays in the image's natural
    /// coordinates, so scaling happens in exactly two places: incoming mouse
    /// points are divided, drawn rects are multiplied.
    var zoomScale: CGFloat = 1 {
        didSet {
            guard zoomScale != oldValue else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    override var isFlipped: Bool { false }

    /// Selection never takes keyboard focus. ⌘C and Esc must keep flowing to
    /// the pin's tracking view, exactly as they do when nothing is selected,
    /// so making a selection can never change what the shortcuts do.
    override var acceptsFirstResponder: Bool { false }

    /// A click on text in an inactive pin must start the selection instead of
    /// being swallowed as the window-activation click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Model

    func setModel(_ model: TextSelectionModel?) {
        self.model = model
        selection = nil
        dragAnchor = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    var isReady: Bool { model != nil }

    var hasSelection: Bool { selection != nil }

    func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        needsDisplay = true
    }

    func selectedText() -> String? {
        guard let model, let selection else { return nil }
        let text = model.text(in: selection)
        return text.isEmpty ? nil : text
    }

    var transcript: String? {
        guard let model, !model.isEmpty else { return nil }
        return model.transcript
    }

    // MARK: - Hit testing

    /// Converts a point in this view into the model's image coordinates.
    private func imagePoint(_ point: CGPoint) -> CGPoint {
        guard zoomScale > 0, zoomScale != 1 else { return point }
        return CGPoint(x: point.x / zoomScale, y: point.y / zoomScale)
    }

    /// Converts an image rect into this view's drawing coordinates.
    private func viewRect(_ rect: CGRect) -> CGRect {
        guard zoomScale != 1 else { return rect }
        return CGRect(
            x: rect.minX * zoomScale,
            y: rect.minY * zoomScale,
            width: rect.width * zoomScale,
            height: rect.height * zoomScale
        )
    }

    /// Where the pin decides between the arrow and the I-beam cursor.
    func isOverText(_ point: CGPoint) -> Bool {
        guard let model else { return false }
        return model.lineIndex(at: imagePoint(point)) != nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let model, let superview else { return nil }
        let local = imagePoint(convert(point, from: superview))
        return model.lineIndex(at: local) != nil ? self : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let model else { return }
        for line in model.lines {
            let box = line.rect.insetBy(dx: -TextSelectionModel.hitInset.width, dy: -TextSelectionModel.hitInset.height)
            addCursorRect(viewRect(box), cursor: .iBeam)
        }
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        guard let model else { return }
        window?.makeKeyAndOrderFront(nil)
        if let host = superview {
            window?.makeFirstResponder(host)
        }
        let point = imagePoint(convert(event.locationInWindow, from: nil))
        guard let lineIndex = model.lineIndex(at: point) else { return }
        let character = model.characterIndex(inLine: lineIndex, at: point)

        if event.clickCount >= 2 {
            let line = model.lines[lineIndex]
            selection = TextSelectionRange(
                startLine: lineIndex,
                startCharacter: 0,
                endLine: lineIndex,
                endCharacter: line.text.count
            )
            dragAnchor = nil
            needsDisplay = true
            return
        }

        dragAnchor = (lineIndex, character)
        selection = TextSelectionRange(
            startLine: lineIndex,
            startCharacter: character,
            endLine: lineIndex,
            endCharacter: character
        )
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let model, let anchor = dragAnchor else { return }
        let point = imagePoint(convert(event.locationInWindow, from: nil))
        let lineIndex = model.lineIndex(at: point) ?? model.clampedLineIndex(at: point)
        let character = model.characterIndex(inLine: lineIndex, at: point)
        selection = model.makeRange(
            anchor: (line: anchor.line, character: anchor.character),
            focus: (line: lineIndex, character: character)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragAnchor = nil
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let selection else { return }
        let rects = model.selectionRects(selection)
        guard !rects.isEmpty else { return }
        NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35).setFill()
        for rect in rects {
            // A tiny vertical padding makes one-line selections look like a
            // normal text highlight instead of a hairline.
            viewRect(rect).insetBy(dx: -0.5, dy: -1).fill()
        }
    }
}
