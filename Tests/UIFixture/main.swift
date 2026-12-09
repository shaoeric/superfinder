import AppKit
import CoreGraphics
import CoreText

_ = NSApplication.shared

var failureCount = 0
var checkCount = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checkCount += 1
    if !condition() {
        failureCount += 1
        print("FAIL: \(message)")
    }
}

func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String) {
    checkCount += 1
    if lhs != rhs {
        failureCount += 1
        print("FAIL: \(message): \(lhs) != \(rhs)")
    }
}

extension NSView {
    var allSubviewsRecursively: [NSView] {
        subviews + subviews.flatMap(\.allSubviewsRecursively)
    }
}

func makeTextImage(width: Int, height: Int, text: String) -> CGImage {
    let scale = 2
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil,
        width: width * scale,
        height: height * scale,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22),
        .foregroundColor: NSColor.black
    ]
    let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes)
    )
    context.textPosition = CGPoint(x: 10, y: CGFloat(height) / 2 - 8)
    CTLineDraw(line, context)
    return context.makeImage()!
}

func makeImage(width: Int, height: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(NSColor.systemTeal.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

// MARK: - Toolbar swatches

do {
    let toolbar = CaptureToolbar()
    toolbar.contentView?.layoutSubtreeIfNeeded()

    // The toolbar is a fixed light surface (#EBEBEB) with dark chrome.
    let expectedBackground = CaptureToolbar.backgroundColor.usingColorSpace(.sRGB)
    if let expectedBackground {
        checkEqual(Int((expectedBackground.redComponent * 255).rounded()), 235, "toolbar background is #EBEBEB (red)")
        checkEqual(Int((expectedBackground.greenComponent * 255).rounded()), 235, "toolbar background is #EBEBEB (green)")
        checkEqual(Int((expectedBackground.blueComponent * 255).rounded()), 235, "toolbar background is #EBEBEB (blue)")
    } else {
        check(false, "toolbar background color converts to sRGB")
    }
    if let cg = toolbar.contentView?.layer?.backgroundColor,
       let applied = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) {
        checkEqual(Int((applied.redComponent * 255).rounded()), 235, "toolbar applies the light background")
    } else {
        check(false, "toolbar content view has a light background layer")
    }

    let swatches = toolbar.contentView?.allSubviewsRecursively.compactMap { $0 as? ColorSwatchButton } ?? []
    checkEqual(swatches.count, 3, "toolbar exposes one color swatch per drawing tool")
    check(swatches.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 }, "toolbar swatches are laid out")
    check(swatches.allSatisfy { $0.title.isEmpty && $0.attributedTitle.string.isEmpty }, "color swatches do not draw a default button title")
    let toolbarButtons = toolbar.contentView?.allSubviewsRecursively.compactMap { $0 as? NSButton } ?? []
    let iconButtons = toolbarButtons.filter { $0.image != nil && !($0 is ColorSwatchButton) }
    check(iconButtons.count >= 11, "toolbar exposes all icon buttons")
    check(iconButtons.allSatisfy { $0.title.isEmpty }, "toolbar icon buttons do not draw default titles")
    if let tint = iconButtons.first?.contentTintColor?.usingColorSpace(.sRGB) {
        check(tint.brightnessComponent < 0.5, "toolbar icons are dark on the light background")
    } else {
        check(false, "toolbar icon buttons have a content tint")
    }
    let fillControls = toolbar.contentView?.allSubviewsRecursively.compactMap { $0 as? NSSegmentedControl } ?? []
    if let fill = fillControls.first(where: { $0.segmentCount == 2 }) {
        check(fill.image(forSegment: 0) != nil, "mode switch has an outline rectangle icon")
        check(fill.image(forSegment: 1) != nil, "mode switch has a filled rectangle icon")
        checkEqual(fill.selectedSegment, 0, "mode switch initially highlights non-filled")
        check(fill.trackingMode == .selectOne, "mode switch highlights the current selection")
    } else {
        check(false, "rectangle properties expose the non-filled/filled switch")
    }
    let defaults = ScreenshotDefaults()
    check(!defaults.rectangleFilled, "rectangles default to non-filled")

    let textIcon = TextToolIcon.make()
    checkEqual(textIcon.size, NSSize(width: 18, height: 18), "text tool has a fixed-size T icon")
    check(textIcon.isTemplate, "text tool T icon follows the button tint")
    if let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 18,
        pixelsHigh: 18,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        textIcon.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.bitmapData {
            var ink = 0
            for pixel in 0..<(18 * 18) where data[pixel * 4 + 3] > 10 {
                ink += 1
            }
            check(ink > 20, "T icon actually draws visible ink")
        } else {
            check(false, "T icon bitmap data")
        }
    } else {
        check(false, "T icon bitmap")
    }
    check(toolbar.canBecomeKey, "screenshot toolbar can become key")
    check(
        toolbar.level.rawValue > NSWindow.Level.screenSaver.rawValue,
        "screenshot toolbar is above the overlay"
    )
    toolbar.orderOut(nil)
}

// MARK: - Color palette

do {
    let palette = ColorPalettePanel.shared
    palette.contentView?.layoutSubtreeIfNeeded()
    let swatches = palette.contentView?.allSubviewsRecursively.compactMap { $0 as? ColorSwatchButton } ?? []
    checkEqual(swatches.count, 12, "palette exposes the preset swatches")
    check(swatches.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 }, "palette swatches are laid out")
    check(swatches.allSatisfy { $0.title.isEmpty && $0.attributedTitle.string.isEmpty }, "palette swatches do not draw a default button title")
    check(palette.frame.width >= 200, "palette has room for two swatch rows")
    check(
        palette.level.rawValue > NSWindow.Level.screenSaver.rawValue + 1,
        "palette is above the toolbar and overlay"
    )
    check(!palette.isVisible, "palette is hidden until requested")
    palette.dismissAll()

    let toast = ScreenshotToast.shared
    check(toast.ignoresMouseEvents, "copy toast never intercepts clicks")
    check(toast.level.rawValue > palette.level.rawValue, "copy toast is above the palette")
    check(!toast.isVisible, "copy toast is hidden until requested")
}

// MARK: - Selection HUD

do {
    let hud = CaptureHUD()
    if let cg = hud.contentView?.layer?.backgroundColor,
       let background = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) {
        checkEqual(
            Int((background.redComponent * 255).rounded()),
            235,
            "selection HUD uses the light #EBEBEB background"
        )
    } else {
        check(false, "selection HUD exposes a light background layer")
    }

    let swatch = hud.contentView?.allSubviewsRecursively.first {
        $0.identifier?.rawValue == "hudColorSwatch"
    }
    check(swatch != nil, "selection HUD exposes a color chip")
    hud.updateColor(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
    if let cg = swatch?.layer?.backgroundColor,
       let color = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) {
        checkEqual(Int((color.redComponent * 255).rounded()), 255, "HUD chip shows the sampled red component")
        checkEqual(Int((color.greenComponent * 255).rounded()), 128, "HUD chip shows the sampled green component")
    } else {
        check(false, "HUD color chip applies a sampled color")
    }
    hud.updateColor(nil)
    if let cg = swatch?.layer?.backgroundColor, let color = NSColor(cgColor: cg) {
        check(color.alphaComponent < 0.01, "HUD color chip clears when no pixel is selected")
    } else {
        check(false, "HUD color chip can be cleared")
    }
    hud.hide()
}

// MARK: - Pinned image window

do {
    let source = makeImage(width: 200, height: 120)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 200, height: 120),
        image: source,
        workingScale: 2
    )
    let selection = CaptureSelection(rect: CGRect(x: 20, y: 20, width: 100, height: 60))
    let document = ScreenshotDocument(selection: selection, workingScale: 2, baseImage: captured.image)
    let session = PinEditingSession(capturedScreen: captured, document: document)
    let pin = PinnedImageWindow(
        image: source,
        pointSize: CGSize(width: 100, height: 60),
        screenFrame: captured.appKitFrame,
        editingSession: session
    )

    check(pin.canBecomeKey, "pin window can become key")
    checkEqual(pin.level, .floating, "pin stays at floating window level")
    check(pin.editingSession === session, "pin keeps the editing session")
    checkEqual(pin.displaySize, CGSize(width: 100, height: 60), "pin starts at the selection size")

    guard let tracking = pin.contentView as? PinTrackingView else {
        print("FAIL: pin content view is not PinTrackingView")
        exit(1)
    }
    check(tracking.acceptsFirstMouse(for: nil), "an inactive pin starts dragging on the first click")
    let pinClipboard = NSPasteboard(name: NSPasteboard.Name("com.shaobt.superfinder.uitest.pin"))
    pinClipboard.clearContents()
    pin.pasteboard = pinClipboard
    let event = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [.command],
        timestamp: 0,
        windowNumber: pin.windowNumber,
        context: nil,
        characters: "c",
        charactersIgnoringModifiers: "c",
        isARepeat: false,
        keyCode: 8
    )!
    let handled = tracking.performKeyEquivalent(with: event)
    check(handled, "pin handles ⌘C as a key equivalent")
    check(pinClipboard.data(forType: .png) != nil, "⌘C without a text selection copies the pinned image")
    checkEqual(pinClipboard.string(forType: .string), nil, "⌘C without a text selection copies no text")

    let idleMenu = tracking.makeContextMenu()
    checkEqual(
        idleMenu.items.first { $0.title == "复制贴图" }?.keyEquivalent,
        "c",
        "with nothing selected the menu advertises ⌘C for the image"
    )
    checkEqual(
        idleMenu.items.first { $0.title == "复制选中文本" }?.keyEquivalent,
        "",
        "with nothing selected copy-selected-text carries no shortcut"
    )

    pin.setFrameOrigin(CGPoint(x: 300, y: 300))
    let frameBefore = pin.frame
    pin.update(image: source, pointSize: CGSize(width: 120, height: 80), editingSession: session)
    checkEqual(pin.displaySize, CGSize(width: 120, height: 80), "pin updates its display size")
    checkEqual(pin.frame.size, CGSize(width: 120, height: 80), "pin window resizes with the crop")
    checkEqual(
        pin.frame.origin,
        CGPoint(x: frameBefore.minX, y: frameBefore.maxY - 80),
        "pin keeps its top-left corner when resized"
    )
    check(pin.editingSession === session, "pin keeps its session after resize")

    var pinClosed = false
    pin.onClose = { pinClosed = true }
    let other = PinnedImageWindow(
        image: source,
        pointSize: CGSize(width: 60, height: 40),
        screenFrame: captured.appKitFrame,
        editingSession: session
    )
    let escape = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: pin.windowNumber,
        context: nil,
        characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false,
        keyCode: 53
    )!
    tracking.keyDown(with: escape)
    check(pinClosed, "Esc closes the focused pin")
    check(!pin.isVisible, "closed pin is ordered out")
    check(pin.image == nil && pin.imageData == nil, "closed pin releases its image data")
    check(pin.editingSession == nil, "closed pin releases its editing session")
    check(other.image != nil && other.editingSession != nil, "closing one pin leaves other pins intact")
    other.close()
}


// MARK: - Pinned image text layer

do {
    let source = makeImage(width: 400, height: 240)
    let pin = PinnedImageWindow(
        image: source,
        pointSize: CGSize(width: 200, height: 120),
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
    )
    let overlays = pin.contentView?.allSubviewsRecursively.compactMap { $0 as? PinTextOverlayView } ?? []
    checkEqual(overlays.count, 1, "pin hosts exactly one text layer")
    guard let overlay = overlays.first else {
        check(false, "pin text layer")
        exit(1)
    }
    check(!overlay.acceptsFirstResponder, "the text layer never steals keyboard focus from the pin")
    check(overlay.acceptsFirstMouse(for: nil), "the first click on text of an inactive pin starts a selection")
    check(!overlay.hasSelection, "no text selection before recognition")
    checkEqual(
        overlay.hitTest(CGPoint(x: 100, y: 60)).map { String(describing: type(of: $0)) },
        nil,
        "without a model every click falls through to the pin drag"
    )
    check(pin.image === source, "text layer never replaces the pinned bitmap")

    func makeLine(_ text: String, rect: CGRect) -> RecognizedTextLine {
        RecognizedTextLine(text: text, rect: rect) { index in
            guard index >= 0, index < text.count else { return nil }
            return CGRect(x: rect.minX + CGFloat(index) * 10, y: rect.minY, width: 10, height: rect.height)
        }
    }
    let model = TextSelectionModel(lines: [
        makeLine("abc", rect: CGRect(x: 10, y: 60, width: 30, height: 14)),
        makeLine("def", rect: CGRect(x: 10, y: 30, width: 30, height: 14))
    ])
    overlay.setModel(model)
    check(overlay.isReady, "model makes the text layer interactive")
    checkEqual(
        overlay.hitTest(CGPoint(x: 12, y: 65)).map { String(describing: type(of: $0)) },
        "PinTextOverlayView",
        "clicks over text go to the text layer"
    )
    checkEqual(overlay.hitTest(CGPoint(x: 150, y: 100)), nil, "clicks off text still drag the pin")

    func send(_ type: NSEvent.EventType, at point: CGPoint) {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: pin.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else { return }
        switch type {
        case .leftMouseDown: overlay.mouseDown(with: event)
        case .leftMouseDragged: overlay.mouseDragged(with: event)
        case .leftMouseUp: overlay.mouseUp(with: event)
        default: break
        }
    }

    send(.leftMouseDown, at: CGPoint(x: 12, y: 65))
    send(.leftMouseDragged, at: CGPoint(x: 32, y: 65))
    send(.leftMouseUp, at: CGPoint(x: 32, y: 65))
    check(overlay.hasSelection, "dragging over text creates a selection")
    checkEqual(overlay.selectedText(), "ab", "selection covers the dragged characters")

    let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.shaobt.superfinder.uitest.text"))
    pin.pasteboard = pasteboard
    if let tracking = pin.contentView as? PinTrackingView,
       let commandC = NSEvent.keyEvent(
           with: .keyDown,
           location: .zero,
           modifierFlags: [.command],
           timestamp: 0,
           windowNumber: pin.windowNumber,
           context: nil,
           characters: "c",
           charactersIgnoringModifiers: "c",
           isARepeat: false,
           keyCode: 8
       ) {
        pasteboard.clearContents()
        check(tracking.performKeyEquivalent(with: commandC), "⌘C is handled while text is selected")
        checkEqual(pasteboard.string(forType: .string), "ab", "⌘C copies the selected text")
        check(pasteboard.data(forType: .png) == nil, "⌘C with a selection keeps the bitmap off the clipboard")
    } else {
        check(false, "pin routes ⌘C through its tracking view")
    }

    check(ScreenshotPasteboard.copy(text: overlay.selectedText() ?? "", to: pasteboard), "selected text can be copied")
    checkEqual(pasteboard.string(forType: .string), "ab", "clipboard holds the selected text")

    if let tracking = pin.contentView as? PinTrackingView {
        let menu = tracking.makeContextMenu()
        let titles = menu.items.map(\.title)
        check(titles.contains("复制选中文本"), "pin menu exposes copy-selected-text")
        check(titles.contains("复制全部文本"), "pin menu exposes copy-all-text")
        check(titles.contains("复制贴图"), "pin menu keeps copying the image")
        check(titles.contains("识别结果…"), "pin menu exposes the proofreading panel")
        check(
            menu.items.first { $0.title == "复制选中文本" }?.isEnabled == true,
            "copy-selected-text is enabled while text is selected"
        )
        checkEqual(
            menu.items.first { $0.title == "复制选中文本" }?.keyEquivalent,
            "c",
            "with a selection the menu advertises ⌘C for the text"
        )
        checkEqual(
            menu.items.first { $0.title == "复制贴图" }?.keyEquivalent,
            "",
            "with a selection copy-image loses the ⌘C label"
        )
    } else {
        check(false, "pin content view is a PinTrackingView")
    }
}

// MARK: - Pin zoom

do {
    let source = makeImage(width: 400, height: 240)
    let pin = PinnedImageWindow(
        image: source,
        pointSize: CGSize(width: 200, height: 120),
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
    )
    pin.setFrameOrigin(CGPoint(x: 400, y: 400))
    guard let tracking = pin.contentView as? PinTrackingView,
          let overlay = pin.contentView?.allSubviewsRecursively.compactMap({ $0 as? PinTextOverlayView }).first else {
        check(false, "pin exposes its tracking view and text layer")
        exit(1)
    }

    checkEqual(pin.zoomScale, 1, "a pin starts at actual size")
    checkEqual(pin.frame.size, CGSize(width: 200, height: 120), "actual size is the natural point size")

    tracking.handleScrollZoom(delta: 3, precise: false, at: CGPoint(x: 100, y: 60))
    check(pin.zoomScale > 1, "a wheel scroll zooms the pin in")
    checkEqual(pin.frame.size, pin.scaledDisplaySize, "the window follows the zoom")
    checkEqual(overlay.frame.size, pin.frame.size, "the text layer follows the zoom")

    tracking.handleScrollZoom(delta: -3, precise: false, at: CGPoint(x: 100, y: 60))
    checkEqual(pin.zoomScale, 1, "scrolling back lands on actual size")
    checkEqual(pin.frame.size, CGSize(width: 200, height: 120), "actual size restores the exact point size")
    check(pin.image === source, "zooming never replaces the bitmap")
    checkEqual(pin.displaySize, CGSize(width: 200, height: 120), "zooming leaves the natural size alone")

    // Zoom is anchored on the pointer.
    pin.setFrameOrigin(CGPoint(x: 400, y: 400))
    let anchorPoint = CGPoint(x: 30, y: 90)
    let anchorScreenBefore = CGPoint(x: pin.frame.minX + anchorPoint.x, y: pin.frame.minY + anchorPoint.y)
    pin.setZoomScale(2, anchor: anchorPoint)
    checkEqual(pin.zoomScale, 2, "the pin zooms to the requested scale")
    checkEqual(pin.frame.size, CGSize(width: 400, height: 240), "the window doubles at 200%")
    let anchorScreenAfter = CGPoint(
        x: pin.frame.minX + anchorPoint.x * 2,
        y: pin.frame.minY + anchorPoint.y * 2
    )
    checkEqual(anchorScreenAfter, anchorScreenBefore, "the point under the pointer stays put")

    // Text geometry follows the zoom without touching the model.
    func zoomLine(_ text: String, rect: CGRect) -> RecognizedTextLine {
        RecognizedTextLine(text: text, rect: rect) { index in
            guard index >= 0, index < text.count else { return nil }
            return CGRect(x: rect.minX + CGFloat(index) * 10, y: rect.minY, width: 10, height: rect.height)
        }
    }
    overlay.setModel(TextSelectionModel(lines: [
        zoomLine("abc", rect: CGRect(x: 10, y: 60, width: 30, height: 14))
    ]))
    check(overlay.isOverText(CGPoint(x: 24, y: 130)), "the I-beam follows the zoomed text")
    check(!overlay.isOverText(CGPoint(x: 12, y: 65)), "natural-size coordinates no longer hit the zoomed text")

    func sendZoomMouse(_ type: NSEvent.EventType, at point: CGPoint) {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: pin.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else { return }
        switch type {
        case .leftMouseDown: overlay.mouseDown(with: event)
        case .leftMouseDragged: overlay.mouseDragged(with: event)
        case .leftMouseUp: overlay.mouseUp(with: event)
        default: break
        }
    }
    sendZoomMouse(.leftMouseDown, at: CGPoint(x: 24, y: 130))
    sendZoomMouse(.leftMouseDragged, at: CGPoint(x: 64, y: 130))
    sendZoomMouse(.leftMouseUp, at: CGPoint(x: 64, y: 130))
    checkEqual(overlay.selectedText(), "ab", "dragging at 200% selects the same characters")

    // Round trip: many zooms in and out must end exactly at actual size and
    // must never touch the source pixels.
    pin.setZoomScale(1, anchor: nil)
    for _ in 0..<6 { pin.zoom(by: 1.25, anchor: CGPoint(x: 20, y: 20)) }
    check(pin.zoomScale > 3, "repeated zooming reaches the high end")
    check(pin.image === source, "zooming in does not resample the bitmap")
    for _ in 0..<6 { pin.zoom(by: 0.8, anchor: CGPoint(x: 20, y: 20)) }
    checkEqual(pin.zoomScale, 1, "zooming in and out returns to actual size")
    checkEqual(pin.frame.size, CGSize(width: 200, height: 120), "the round trip restores the exact point size")
    check(pin.image === source, "the bitmap survives the round trip untouched")
    check(pin.image?.width == source.width, "the bitmap keeps its pixel width")
    check(pin.image?.height == source.height, "the bitmap keeps its pixel height")
}

// MARK: - Scroll direction settings

do {
    var published: [ScrollDirectionConfiguration] = []
    let view = ScrollDirectionSettingsView(configuration: .standard)
    view.onChange = { published.append($0) }

    checkEqual(view.mousePopup.numberOfItems, 3, "the mouse popup lists all three modes")
    checkEqual(
        view.mousePopup.titleOfSelectedItem,
        "经典（Windows）",
        "the mouse starts on the Windows mode"
    )
    checkEqual(
        view.trackpadPopup.titleOfSelectedItem,
        "自然（跟手）",
        "the trackpad starts on natural"
    )
    check(
        view.mouseDetail.stringValue.contains("滚轮向下"),
        "the mouse detail explains the classic direction"
    )
    check(
        view.trackpadDetail.stringValue.contains("双指上滑"),
        "the trackpad detail explains the natural direction"
    )

    view.mousePopup.selectItem(at: 2)
    view.mouseModeChanged(view.mousePopup)
    checkEqual(published.last?.mouseMode, .natural, "choosing natural changes the mouse")
    checkEqual(published.last?.trackpadMode, .natural, "the trackpad choice is unchanged")
    checkEqual(published.last?.isEnabled, true, "choosing a mode turns the feature on")

    view.enabledCheckbox.state = .off
    view.enabledChanged(view.enabledCheckbox)
    checkEqual(published.last?.isEnabled, false, "unchecking disables the feature")
    checkEqual(published.last?.mouseMode, .natural, "disabling keeps the selected modes")

    view.update(
        configuration: ScrollDirectionConfiguration(
            isEnabled: true,
            mouseMode: .classic,
            trackpadMode: .system
        ),
        status: .permissionMissing
    )
    checkEqual(
        view.mousePopup.titleOfSelectedItem,
        "经典（Windows）",
        "update restores the mouse selection"
    )
    checkEqual(
        view.trackpadPopup.titleOfSelectedItem,
        "跟随系统",
        "update restores the trackpad selection"
    )
    check(
        view.mouseDetail.stringValue.contains("滚轮向下"),
        "update restores the mouse explanation"
    )
    check(view.statusLabel.stringValue.contains("辅助功能"), "a missing permission is visible")
    check(!view.grantButton.isHidden, "the permission button appears")
    check(!view.recheckButton.isHidden, "the recheck button appears")

    view.update(configuration: .standard, status: .active)
    check(view.statusLabel.stringValue.contains("已生效"), "an active tap is visible")
    check(view.grantButton.isHidden, "the permission button hides once active")
    check(view.recheckButton.isHidden, "recheck hides once active")
}

// MARK: - Scroll tap vs. pin zoom

do {
    let source = makeImage(width: 400, height: 240)
    let pin = PinnedImageWindow(
        image: source,
        pointSize: CGSize(width: 200, height: 120),
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
    )
    pin.setFrameOrigin(CGPoint(x: 300, y: 300))
    guard let tracking = pin.contentView as? PinTrackingView else {
        check(false, "pin exposes its tracking view")
        exit(1)
    }

    // Synthetic CGEvents carry timestamp 0, which the journal deliberately
    // ignores; give each test event a unique, realistic timestamp.
    var nextTimestamp: UInt64 = 9_000_000_000
    func makeWheelEvent(deltaY: Int32) -> (NSEvent, UInt64)? {
        guard let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ) else { return nil }
        nextTimestamp += 1
        cgEvent.timestamp = nextTimestamp
        cgEvent.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(deltaY))
        guard let event = NSEvent(cgEvent: cgEvent) else { return nil }
        return (event, cgEvent.timestamp)
    }

    ScrollFlipJournal.shared.reset()
    pin.setZoomScale(1, anchor: nil)
    guard let (plain, _) = makeWheelEvent(deltaY: 4) else {
        check(false, "a synthetic wheel event can be built")
        exit(1)
    }
    check(plain.scrollingDeltaY > 0, "a wheel-up event arrives with a positive delta")
    tracking.scrollWheel(with: plain)
    check(pin.zoomScale > 1, "an untouched wheel-up event zooms the pin in")

    pin.setZoomScale(1, anchor: nil)
    guard let (flipped, stamp) = makeWheelEvent(deltaY: 4) else {
        check(false, "a second synthetic wheel event can be built")
        exit(1)
    }
    ScrollFlipJournal.shared.record(timestamp: stamp)
    tracking.scrollWheel(with: flipped)
    check(
        pin.zoomScale < 1,
        "an event inverted by the scroll tap is un-flipped before zooming"
    )
}

// MARK: - Recognition end to end

do {
    let textImage = makeTextImage(width: 300, height: 80, text: "你好 SuperFinder")
    let pointSize = CGSize(width: 300, height: 80)

    let semaphore = DispatchSemaphore(value: 0)
    var recognized: TextSelectionModel?
    Task.detached {
        recognized = await TextRecognitionService.shared.recognize(textImage, pointSize: pointSize)
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + 30)

    check(recognized != nil, "Vision recognises text in a bitmap")
    check((recognized?.transcript ?? "").contains("SuperFinder"), "transcript contains the rendered text")
    if let line = recognized?.lines.first {
        check(!line.text.isEmpty, "recognised line carries text")
        check(line.characterRect(0) != nil, "character boxes are available for selection")
        check(
            recognized?.lineIndex(at: CGPoint(x: line.rect.midX, y: line.rect.midY)) != nil,
            "the recognised line is hit-testable at its own centre"
        )
    } else {
        check(false, "recognised lines")
    }

    let pin = PinnedImageWindow(image: textImage, pointSize: pointSize, screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
    guard let overlay = pin.contentView?.allSubviewsRecursively.compactMap({ $0 as? PinTextOverlayView }).first else {
        check(false, "pin text layer")
        exit(1)
    }
    pin.ensureTextRecognition()
    let deadline = Date().addingTimeInterval(30)
    while Date() < deadline, !overlay.isReady {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    check(overlay.isReady, "pin recognition finishes")

    if let model = overlay.model, let line = model.lines.first {
        func send(_ type: NSEvent.EventType, at point: CGPoint) {
            guard let event = NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: pin.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ) else { return }
            switch type {
            case .leftMouseDown: overlay.mouseDown(with: event)
            case .leftMouseDragged: overlay.mouseDragged(with: event)
            case .leftMouseUp: overlay.mouseUp(with: event)
            default: break
            }
        }
        let y = line.rect.midY
        send(.leftMouseDown, at: CGPoint(x: line.rect.minX + 2, y: y))
        send(.leftMouseDragged, at: CGPoint(x: line.rect.maxX - 2, y: y))
        send(.leftMouseUp, at: CGPoint(x: line.rect.maxX - 2, y: y))
        check(overlay.hasSelection, "dragging a recognised line selects text")
        let selected = overlay.selectedText() ?? ""
        check(!selected.isEmpty, "selection produces text")
        check(line.text.contains(selected) || selected.contains("SuperFinder"), "selected text belongs to the line")

        // Full path: real OCR result, real drag, real ⌘C, real clipboard.
        let ocrPasteboard = NSPasteboard(name: NSPasteboard.Name("com.shaobt.superfinder.uitest.ocr"))
        ocrPasteboard.clearContents()
        pin.pasteboard = ocrPasteboard
        if let tracking = pin.contentView as? PinTrackingView,
           let commandC = NSEvent.keyEvent(
               with: .keyDown,
               location: .zero,
               modifierFlags: [.command],
               timestamp: 0,
               windowNumber: pin.windowNumber,
               context: nil,
               characters: "c",
               charactersIgnoringModifiers: "c",
               isARepeat: false,
               keyCode: 8
           ) {
            check(tracking.performKeyEquivalent(with: commandC), "⌘C is handled on a recognised pin")
            checkEqual(
                ocrPasteboard.string(forType: .string),
                selected,
                "⌘C copies the recognised selection verbatim"
            )
        } else {
            check(false, "recognised pin exposes its tracking view")
        }
    } else {
        check(false, "pin text model")
    }
}

print("")
print("UI tests: \(checkCount) checks, \(failureCount) failure(s)")
if failureCount > 0 {
    exit(1)
}
print("ALL UI TESTS PASSED")
