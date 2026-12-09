import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

final class PinnedImageWindow: NSPanel, NSWindowDelegate {
    private(set) var image: CGImage?
    private(set) var imageData: Data?
    private(set) var displaySize: CGSize
    /// How many points the pin is drawn across per natural point. Zooming only
    /// changes this number; the bitmap itself is never resized or re-encoded.
    private(set) var zoomScale: CGFloat = 1
    private(set) var editingSession: PinEditingSession?
    private let imageLayer = CALayer()
    private let closeButton = NSButton()
    private let trackingView: PinTrackingView
    private let textOverlay = PinTextOverlayView()
    private var textTask: Task<Void, Never>?
    private var textRecognitionRequested = false
    private var pendingTextAction: ((TextSelectionModel?) -> Void)?
    /// Clipboard used by ⌘C and the menu. Injectable so the UI tests can
    /// verify the real shortcut path without touching the user's clipboard.
    var pasteboard: NSPasteboard = .general
    var onClose: (() -> Void)?
    var onShowToolbar: (() -> Void)?
    /// Called when the pin becomes key. The screenshot controller uses it to
    /// keep its pin list in back-to-front order for compositing.
    var onFocus: (() -> Void)?

    init(
        image: CGImage,
        pointSize: CGSize,
        screenFrame: CGRect,
        editingSession: PinEditingSession? = nil
    ) {
        self.image = image
        self.displaySize = pointSize
        self.editingSession = editingSession
        self.trackingView = PinTrackingView(frame: CGRect(origin: .zero, size: pointSize))
        let origin = Self.initialOrigin(pointSize: pointSize, screenFrame: screenFrame)
        super.init(
            contentRect: CGRect(origin: origin, size: pointSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // A fractional content origin makes AppKit round each frame edge
        // outward, growing the window by up to a point; the bitmap would then
        // be stretched to fill it. Re-assert the exact size on a whole-point
        // origin so a fresh pin is pixel-exact.
        setFrame(
            CGRect(
                origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()),
                size: PinZoom.windowSize(for: pointSize, zoom: 1)
            ),
            display: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isFloatingPanel = true
        delegate = self

        trackingView.wantsLayer = true
        trackingView.layer?.backgroundColor = NSColor.clear.cgColor
        imageLayer.frame = trackingView.bounds
        imageLayer.contents = image
        imageLayer.contentsGravity = .resize
        // Mipmapped minification keeps text readable when zoomed out, and both
        // filters only ever read the source image, so zooming cannot degrade it.
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        imageLayer.cornerRadius = 2
        imageLayer.masksToBounds = true
        trackingView.layer?.addSublayer(imageLayer)

        // Sits above the bitmap and below the close button. It only receives
        // mouse events over recognised text, so dragging the pin and clicking
        // the close button keep working everywhere else. The cursor comes from
        // this view's cursor rects, which use exactly the same geometry as hit
        // testing and the highlight.
        textOverlay.frame = trackingView.bounds
        textOverlay.autoresizingMask = [.width, .height]
        trackingView.addSubview(textOverlay)

        trackingView.onMouseEntered = { [weak self] in
            self?.closeButton.isHidden = false
            self?.ensureTextRecognition()
        }
        trackingView.onMouseExited = { [weak self] in self?.closeButton.isHidden = true }
        trackingView.cursorProvider = { [weak self] point in
            guard let self, self.textOverlay.isOverText(point) else { return .arrow }
            return .iBeam
        }
        trackingView.onCopy = { [weak self] in self?.performCopyShortcut() }
        trackingView.onShowToolbar = { [weak self] in self?.onShowToolbar?() }

        closeButton.title = ""
        closeButton.alternateTitle = ""
        closeButton.attributedTitle = NSAttributedString(string: "")
        closeButton.bezelStyle = .circular
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭贴图")
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closeAction)
        closeButton.frame = CGRect(x: pointSize.width - 24, y: pointSize.height - 24, width: 18, height: 18)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        closeButton.isHidden = true
        trackingView.addSubview(closeButton)
        contentView = trackingView
        // The content view assignment can resize the window; re-apply so the
        // bitmap is drawn at its exact size even when the natural size has a
        // fractional point (an odd pixel count on a 2x screen).
        applyZoomGeometry()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Replaces the displayed bitmap after the pin has been edited again.
    /// The top-left corner stays fixed when the crop size changes.
    func update(image: CGImage, pointSize: CGSize, editingSession: PinEditingSession? = nil) {
        resetTextRecognition()
        self.image = image
        self.imageData = nil
        self.displaySize = pointSize
        self.zoomScale = 1
        if let editingSession {
            self.editingSession = editingSession
        }
        imageLayer.contents = image

        var newFrame = frame
        let topLeft = CGPoint(x: newFrame.minX, y: newFrame.maxY)
        newFrame.size = PinZoom.windowSize(for: pointSize, zoom: 1)
        newFrame.origin = CGPoint(
            x: topLeft.x.rounded(),
            y: (topLeft.y - newFrame.size.height).rounded()
        )
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(newFrame) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            newFrame.origin.x = min(max(newFrame.origin.x, visible.minX + 4), visible.maxX - newFrame.width - 4)
            newFrame.origin.y = min(max(newFrame.origin.y, visible.minY + 4), visible.maxY - newFrame.height - 4)
            newFrame.origin.x = newFrame.origin.x.rounded()
            newFrame.origin.y = newFrame.origin.y.rounded()
        }
        setFrame(newFrame, display: true)
        applyZoomGeometry()
    }

    // MARK: - Zoom

    /// The window's content size in points at the current zoom, in whole
    /// points because AppKit rounds window frames anyway.
    var scaledDisplaySize: CGSize {
        PinZoom.windowSize(for: displaySize, zoom: zoomScale)
    }

    /// The bitmap's exact drawn size at the current zoom. It differs from
    /// `scaledDisplaySize` only by the sub-point strip that whole-point window
    /// rounding leaves at the top right; drawing the image at its exact size
    /// keeps 100% pixel-for-pixel instead of stretching it to fill that strip.
    var imageDisplaySize: CGSize {
        CGSize(width: displaySize.width * zoomScale, height: displaySize.height * zoomScale)
    }

    /// Changes the zoom. `anchor` is a point in this window's content
    /// coordinates (the pointer, normally) that must keep its screen position.
    @discardableResult
    func setZoomScale(_ proposed: CGFloat, anchor: CGPoint? = nil) -> CGFloat {
        let newScale = PinZoom.normalized(proposed)
        guard newScale != zoomScale else { return zoomScale }

        let oldSize = scaledDisplaySize
        let anchorPoint = anchor ?? CGPoint(x: oldSize.width / 2, y: oldSize.height / 2)
        zoomScale = newScale
        let newSize = scaledDisplaySize
        var origin = PinZoom.anchoredOrigin(
            oldOrigin: frame.origin,
            oldSize: oldSize,
            newSize: newSize,
            anchor: anchorPoint
        )
        if let windowScreen = screen ?? NSScreen.main {
            origin = PinZoom.clampedOrigin(origin, size: newSize, visibleFrame: windowScreen.visibleFrame)
            // AppKit rounds fractional window origins anyway; doing it here
            // keeps the anchor math and the real frame in agreement.
            origin.x = origin.x.rounded()
            origin.y = origin.y.rounded()
        }
        setFrame(CGRect(origin: origin, size: newSize), display: true)
        applyZoomGeometry()
        return zoomScale
    }

    @discardableResult
    func zoom(by factor: CGFloat, anchor: CGPoint? = nil) -> CGFloat {
        guard factor.isFinite, factor > 0 else { return zoomScale }
        return setZoomScale(zoomScale * factor, anchor: anchor)
    }

    /// Applies the zoom to the subviews. Only point sizes change: the layer
    /// keeps the original `CGImage` as its contents, so every level is drawn
    /// from the source pixels and round trips cannot accumulate resampling.
    private func applyZoomGeometry() {
        let size = scaledDisplaySize
        // Implicit animations would stretch the old frame into the new one and
        // show a smeared intermediate image.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackingView.frame = CGRect(origin: .zero, size: size)
        imageLayer.frame = CGRect(origin: .zero, size: imageDisplaySize)
        textOverlay.zoomScale = zoomScale
        CATransaction.commit()
        closeButton.frame = CGRect(x: size.width - 24, y: size.height - 24, width: 18, height: 18)
        textOverlay.needsDisplay = true
        invalidateCursorRects(for: textOverlay)
    }

    func copyToPasteboard() {
        guard let image else { return }
        guard ScreenshotPasteboard.copy(image: image, to: pasteboard) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        ScreenshotToast.shared.show("已复制到剪贴板", near: frame, on: screen ?? NSScreen.main)
    }

    /// ⌘C copies the selected text when the pin has one and the bitmap
    /// otherwise. The key path and the context menu share this entry point, so
    /// the shortcut always does exactly what the menu advertises.
    func performCopyShortcut() {
        switch LiveTextPolicy.pinCopyTarget(hasSelection: textOverlay.hasSelection) {
        case .selectedText:
            copySelectedText()
        case .image:
            copyToPasteboard()
        }
    }

    /// Makes the pin the key window and gives its tracking view first responder
    /// immediately, so ⌘C works right after pinning without an extra click.
    func focusForKeyboard() {
        makeKeyAndOrderFront(nil)
        makeFirstResponder(trackingView)
    }

    // MARK: - Text selection

    var hasTextSelection: Bool { textOverlay.hasSelection }

    /// Escape clears a text selection first; only a second Escape closes the
    /// pin, so an accidental selection never throws the image away.
    func handleEscape() {
        switch LiveTextPolicy.pinEscapeAction(hasSelection: textOverlay.hasSelection) {
        case .clearSelection:
            textOverlay.clearSelection()
        default:
            close()
        }
    }

    /// Recognises the bitmap once. Hovering is the only trigger, so a pin that
    /// is never touched never pays for OCR.
    func ensureTextRecognition() {
        guard !textRecognitionRequested else { return }
        guard let image else { return }
        textRecognitionRequested = true
        let pointSize = displaySize
        textTask = Task { [weak self] in
            let model = await TextRecognitionService.shared.recognize(image, pointSize: pointSize)
            guard !Task.isCancelled, let self else { return }
            self.applyTextModel(model)
        }
    }

    private func resetTextRecognition() {
        textTask?.cancel()
        textTask = nil
        textRecognitionRequested = false
        pendingTextAction = nil
        textOverlay.setModel(nil)
    }

    private func applyTextModel(_ model: TextSelectionModel?) {
        textOverlay.setModel(model)
        let action = pendingTextAction
        pendingTextAction = nil
        action?(model)
    }

    private func withTextModel(_ body: @escaping (TextSelectionModel?) -> Void) {
        if let model = textOverlay.model {
            body(model)
            return
        }
        if textRecognitionRequested {
            body(nil)
            return
        }
        pendingTextAction = body
        ensureTextRecognition()
    }

    /// Copies exactly what the highlight covers. Without a usable selection
    /// this never falls back to the whole transcript, because a stray ⌘C must
    /// not silently put the entire screenshot's text on the clipboard.
    func copySelectedText() {
        guard let selected = textOverlay.selectedText(),
              !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            ScreenshotToast.shared.show("没有选中文字", near: frame, on: screen ?? NSScreen.main)
            return
        }
        copy(text: selected, label: "已复制选中文本")
    }

    func copyAllText() {
        withTextModel { [weak self] model in
            guard let self else { return }
            guard let text = model?.transcript, !text.isEmpty else {
                ScreenshotToast.shared.show(
                    "没有识别到文字",
                    near: self.frame,
                    on: self.screen ?? NSScreen.main
                )
                return
            }
            self.copy(text: text, label: "已复制全部文本")
        }
    }

    func showTextPanel() {
        withTextModel { [weak self] model in
            guard let self else { return }
            TextRecognitionPanel.shared.present(
                text: model?.transcript ?? "",
                near: self.frame,
                on: self.screen,
                onCopy: { [weak self] text in
                    self?.copy(text: text, label: "已复制文字")
                }
            )
        }
    }

    private func copy(text: String, label: String) {
        guard ScreenshotPasteboard.copy(text: text, to: pasteboard) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        ScreenshotToast.shared.show(
            "\(label)（\(text.count) 字）",
            near: frame,
            on: screen ?? NSScreen.main
        )
    }

    func compressAndHide() {
        guard let image else {
            orderOut(nil)
            return
        }
        imageData = Self.pngData(for: image)
        imageLayer.contents = nil
        self.image = nil
        orderOut(nil)
    }

    func restore() {
        if image == nil, let imageData, let source = CGImageSourceCreateWithData(imageData as CFData, nil),
           let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            image = decoded
            imageLayer.contents = decoded
        }
        orderFrontRegardless()
    }

    override func becomeKey() {
        super.becomeKey()
        onFocus?()
    }

    override func close() {
        orderOut(nil)
        // Drop the heavy backing data immediately, even if AppKit retains the
        // window object briefly. Pins are memory-only and never persisted.
        resetTextRecognition()
        imageLayer.contents = nil
        image = nil
        imageData = nil
        editingSession = nil
        onClose?()
        onClose = nil
        onShowToolbar = nil
    }

    private static func initialOrigin(pointSize: CGSize, screenFrame: CGRect) -> CGPoint {
        let mouse = NSEvent.mouseLocation
        var x = mouse.x - pointSize.width / 2
        var y = mouse.y - pointSize.height - 20
        x = min(max(x, screenFrame.minX + 8), screenFrame.maxX - pointSize.width - 8)
        y = min(max(y, screenFrame.minY + 8), screenFrame.maxY - pointSize.height - 8)
        return CGPoint(x: x, y: y)
    }

    @objc private func closeAction() {
        close()
    }

    private static func pngData(for image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

final class PinTrackingView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    /// Cursor for a point in this view's coordinates; uses the same text model
    /// as hit testing, so the I-beam never appears anywhere selection fails.
    var cursorProvider: ((CGPoint) -> NSCursor)?
    /// ⌘C handler. The pin decides between the selected text and the bitmap,
    /// so this view stays unaware of the text model.
    var onCopy: (() -> Void)?
    var onShowToolbar: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var dragStartScreenPoint: CGPoint?
    private var dragStartWindowOrigin: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    /// A click on an inactive pin must both unlock/activate the panel and start
    /// the drag. Without this, AppKit consumes the first click as the window
    /// activation click and the pin only moves on the second drag.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(self)
        let screenPoint = window.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin
        dragStartScreenPoint = screenPoint
        dragStartWindowOrigin = window.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startScreen = dragStartScreenPoint,
              let startOrigin = dragStartWindowOrigin else { return }
        let current = window.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin
        window.setFrameOrigin(CGPoint(
            x: startOrigin.x + current.x - startScreen.x,
            y: startOrigin.y + current.y - startScreen.y
        ))
    }

    override func mouseUp(with event: NSEvent) {
        dragStartScreenPoint = nil
        dragStartWindowOrigin = nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            (window as? PinnedImageWindow)?.handleEscape()
            return
        }
        let isCopy = event.keyCode == 8 || event.charactersIgnoringModifiers?.lowercased() == "c"
        if event.modifierFlags.contains(.command), isCopy {
            onCopy?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        (window as? PinnedImageWindow)?.handleEscape()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isCopy = event.keyCode == 8 || event.charactersIgnoringModifiers?.lowercased() == "c"
        if event.modifierFlags.contains(.command), isCopy {
            onCopy?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        (cursorProvider?(point) ?? .arrow).set()
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    // MARK: - Zoom

    override func scrollWheel(with event: NSEvent) {
        // Momentum keeps zooming after the fingers stop, which makes the pin
        // feel like it is running away; the gesture itself already zoomed.
        guard event.momentumPhase.isEmpty else { return }
        // The system-wide scroll direction tap may have inverted this event.
        // Zooming should always follow the physical wheel/finger direction, so
        // undo that one flip instead of letting the global setting reverse the
        // zoom feel. Only timestamps recorded by the tap can match.
        var delta = event.scrollingDeltaY
        if let cgEvent = event.cgEvent,
           ScrollFlipJournal.shared.consume(timestamp: cgEvent.timestamp) {
            delta = -delta
        }
        guard delta != 0 else { return }
        handleScrollZoom(
            delta: delta,
            precise: event.hasPreciseScrollingDeltas,
            at: convert(event.locationInWindow, from: nil)
        )
    }

    /// Split out so the fixture can drive the same math without fabricating a
    /// scroll event.
    func handleScrollZoom(delta: CGFloat, precise: Bool, at point: CGPoint) {
        guard let pin = window as? PinnedImageWindow else { return }
        pin.zoom(by: PinZoom.factor(scrollingDeltaY: delta, precise: precise), anchor: point)
    }

    override func magnify(with event: NSEvent) {
        guard let pin = window as? PinnedImageWindow else { return }
        pin.zoom(
            by: 1 + event.magnification,
            anchor: convert(event.locationInWindow, from: nil)
        )
    }

    override func rightMouseDown(with event: NSEvent) {
        (window as? PinnedImageWindow)?.ensureTextRecognition()
        NSMenu.popUpContextMenu(makeContextMenu(), with: event, for: self)
    }

    /// Built on demand so tests can inspect the entries without popping a
    /// modal menu.
    func makeContextMenu() -> NSMenu {
        let pin = window as? PinnedImageWindow
        let state = LiveTextPolicy.pinMenuState(
            hasSelection: pin?.hasTextSelection ?? false
        )

        let menu = NSMenu()
        menu.autoenablesItems = false

        let toolbar = NSMenuItem(title: "显示工具条", action: #selector(showToolbarMenuAction), keyEquivalent: "")
        toolbar.target = self
        menu.addItem(toolbar)
        menu.addItem(.separator())

        let copySelection = NSMenuItem(
            title: "复制选中文本",
            action: #selector(copyTextSelectionMenuAction),
            keyEquivalent: ""
        )
        copySelection.target = self
        copySelection.isEnabled = state.copySelectionEnabled
        // The shortcut label follows the same policy as ⌘C itself: it sits
        // next to the text entry while a selection exists and next to the
        // image entry otherwise.
        copySelection.keyEquivalent = state.copySelectionEnabled ? "c" : ""
        menu.addItem(copySelection)

        let copyAll = NSMenuItem(title: "复制全部文本", action: #selector(copyAllTextMenuAction), keyEquivalent: "")
        copyAll.target = self
        copyAll.isEnabled = state.copyAllEnabled
        menu.addItem(copyAll)

        let copy = NSMenuItem(
            title: "复制贴图",
            action: #selector(copyMenuAction),
            keyEquivalent: state.copySelectionEnabled ? "" : "c"
        )
        copy.target = self
        menu.addItem(copy)
        menu.addItem(.separator())

        let panel = NSMenuItem(title: "识别结果…", action: #selector(showTextPanelMenuAction), keyEquivalent: "")
        panel.target = self
        panel.isEnabled = state.panelEnabled
        menu.addItem(panel)
        menu.addItem(.separator())

        let save = NSMenuItem(title: "保存贴图…", action: #selector(saveMenuAction), keyEquivalent: "")
        save.target = self
        menu.addItem(save)

        let close = NSMenuItem(title: "关闭贴图", action: #selector(closeMenuAction), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        return menu
    }

    @objc private func showToolbarMenuAction() {
        onShowToolbar?()
    }

    @objc private func copyMenuAction() {
        onCopy?()
    }

    @objc private func copyTextSelectionMenuAction() {
        (window as? PinnedImageWindow)?.copySelectedText()
    }

    @objc private func copyAllTextMenuAction() {
        (window as? PinnedImageWindow)?.copyAllText()
    }

    @objc private func showTextPanelMenuAction() {
        (window as? PinnedImageWindow)?.showTextPanel()
    }

    @objc private func closeMenuAction() {
        (window as? PinnedImageWindow)?.close()
    }

    @objc private func saveMenuAction() {
        (window as? PinnedImageWindow)?.saveFromContextMenu()
    }
}

private extension PinnedImageWindow {
    func saveFromContextMenu() {
        let data = imageData ?? image.flatMap { Self.pngDataForSave(image: $0) }
        guard let data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "贴图 \(Self.timestamp()).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func pngDataForSave(image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }
}
