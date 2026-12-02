import AppKit

/// Editable proofreading panel for recognised text.
///
/// The bitmap is never re-rendered: this panel only holds a copy of the
/// transcript so OCR mistakes can be fixed before pasting elsewhere.
final class TextRecognitionPanel: NSPanel {
    static let shared = TextRecognitionPanel()

    private let textView = NSTextView()
    private let hintLabel = NSTextField(labelWithString: "识别结果可以直接修改，确认后再复制。")
    private var onCopy: ((String) -> Void)?

    private init() {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 460, height: 340),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = "识别文字"
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }

    func present(
        text: String,
        near anchor: CGRect,
        on screen: NSScreen?,
        onCopy: @escaping (String) -> Void
    ) {
        self.onCopy = onCopy
        textView.string = text
        position(near: anchor, on: screen)
        makeKeyAndOrderFront(nil)
        textView.selectAll(nil)
    }

    // MARK: - UI

    private func buildUI() {
        let container = NSView()
        contentView = container

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true

        textView.isEditable = true
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.lineBreakMode = .byTruncatingTail

        let copyButton = NSButton(title: "复制", target: self, action: #selector(copyAction))
        copyButton.bezelStyle = .rounded
        copyButton.keyEquivalent = "\r"

        let closeButton = NSButton(title: "关闭", target: self, action: #selector(closeAction))
        closeButton.bezelStyle = .rounded

        let footer = NSStackView(views: [hintLabel, copyButton, closeButton])
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.alignment = .centerY
        hintLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        container.addSubview(scroll)
        container.addSubview(footer)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            footer.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func position(near anchor: CGRect, on screen: NSScreen?) {
        let target = screen ?? NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        guard let target else { return }
        let visible = target.visibleFrame
        let size = frame.size
        var x = anchor.maxX + 12
        if x + size.width > visible.maxX - 8 {
            x = anchor.minX - size.width - 12
        }
        if x < visible.minX + 8 {
            x = visible.midX - size.width / 2
        }
        var y = anchor.midY - size.height / 2
        y = min(max(y, visible.minY + 8), visible.maxY - size.height - 8)
        setFrameOrigin(CGPoint(x: x, y: y))
    }

    @objc private func copyAction() {
        let text = textView.string
        guard !text.isEmpty else {
            NSSound.beep()
            return
        }
        onCopy?(text)
    }

    @objc private func closeAction() {
        onCopy = nil
        orderOut(nil)
    }
}
