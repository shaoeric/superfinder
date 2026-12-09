import AppKit

/// The "滚动方向" section of the settings window.
///
/// Kept independent of the service so the UI fixture can build it offline and
/// drive the popups without touching UserDefaults or creating an event tap.
final class ScrollDirectionSettingsView: NSView {
    let enabledCheckbox = NSButton(
        checkboxWithTitle: "启用滚动方向调整（全系统）",
        target: nil,
        action: nil
    )
    let mousePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let trackpadPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let mouseDetail = NSTextField(labelWithString: "")
    let trackpadDetail = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")
    let grantButton = NSButton(title: "授予辅助功能权限…", target: nil, action: nil)
    let recheckButton = NSButton(title: "重新检测", target: nil, action: nil)

    private(set) var configuration: ScrollDirectionConfiguration
    var onChange: ((ScrollDirectionConfiguration) -> Void)?
    var onRequestPermission: (() -> Void)?
    var onRecheck: (() -> Void)?

    init(configuration: ScrollDirectionConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        buildUI()
        update(configuration: configuration, status: .disabled)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI

    private func buildUI() {
        translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        enabledCheckbox.target = self
        enabledCheckbox.action = #selector(enabledChanged(_:))
        stack.addArrangedSubview(enabledCheckbox)

        configure(popup: mousePopup, action: #selector(mouseModeChanged(_:)))
        configure(popup: trackpadPopup, action: #selector(trackpadModeChanged(_:)))
        mousePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 132).isActive = true
        trackpadPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 132).isActive = true

        let mouseRow = makeRow(title: "鼠标滚轮", popup: mousePopup, detail: mouseDetail)
        let trackpadRow = makeRow(title: "触控板", popup: trackpadPopup, detail: trackpadDetail)
        stack.addArrangedSubview(mouseRow)
        stack.addArrangedSubview(trackpadRow)
        mouseRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        trackpadRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let hint = NSTextField(
            wrappingLabelWithString: "鼠标与触控板分别设置，改完立即生效，重启后仍以这里的设置为准。"
                + "妙控板与妙控鼠标属于连续滚动，使用触控板设置；贴图上的滚轮缩放不受影响。"
        )
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addFullWidth(hint, to: stack)

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        stack.addArrangedSubview(statusLabel)

        grantButton.bezelStyle = .rounded
        grantButton.target = self
        grantButton.action = #selector(grantAction(_:))
        recheckButton.bezelStyle = .rounded
        recheckButton.target = self
        recheckButton.action = #selector(recheckAction(_:))
        let buttons = NSStackView(views: [grantButton, recheckButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.alignment = .centerY
        stack.addArrangedSubview(buttons)
    }

    private func configure(popup: NSPopUpButton, action: Selector) {
        popup.removeAllItems()
        for mode in ScrollDirectionMode.allCases {
            popup.addItem(withTitle: mode.displayName)
        }
        popup.target = self
        popup.action = action
    }

    private func makeRow(
        title: String,
        popup: NSPopUpButton,
        detail: NSTextField
    ) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.widthAnchor.constraint(equalToConstant: 68).isActive = true

        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.lineBreakMode = .byTruncatingTail

        let row = NSStackView(views: [label, popup, detail])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - State

    func update(configuration: ScrollDirectionConfiguration, status: ScrollDirectionStatus) {
        self.configuration = configuration
        enabledCheckbox.state = configuration.isEnabled ? .on : .off
        mousePopup.selectItem(at: index(of: configuration.mouseMode))
        trackpadPopup.selectItem(at: index(of: configuration.trackpadMode))
        updateDetails()

        statusLabel.stringValue = "状态：\(status.displayName)"
        switch status {
        case .active:
            statusLabel.textColor = .systemGreen
        case .permissionMissing, .failed:
            statusLabel.textColor = .systemOrange
        case .disabled, .starting:
            statusLabel.textColor = .secondaryLabelColor
        }

        grantButton.isHidden = !(configuration.isEnabled && (status.needsPermission || status.isFailure))
        recheckButton.isHidden = !(configuration.isEnabled && status != .active && status != .disabled)
    }

    private func updateDetails() {
        mouseDetail.stringValue = configuration.mouseMode.detail(for: .mouse)
        trackpadDetail.stringValue = configuration.trackpadMode.detail(for: .trackpad)
    }

    private func index(of mode: ScrollDirectionMode) -> Int {
        ScrollDirectionMode.allCases.firstIndex(of: mode) ?? 0
    }

    private func selectedMode(_ popup: NSPopUpButton) -> ScrollDirectionMode? {
        let index = popup.indexOfSelectedItem
        guard index >= 0, index < ScrollDirectionMode.allCases.count else { return nil }
        return ScrollDirectionMode.allCases[index]
    }

    private func commit(_ updated: ScrollDirectionConfiguration) {
        configuration = updated
        updateDetails()
        onChange?(updated)
    }

    // MARK: - Actions

    @objc func enabledChanged(_ sender: NSButton) {
        var updated = configuration
        updated.isEnabled = sender.state == .on
        commit(updated)
    }

    @objc func mouseModeChanged(_ sender: NSPopUpButton) {
        guard let mode = selectedMode(sender) else { return }
        var updated = configuration.setting(mode, for: .mouse)
        // Picking a direction is an unambiguous request to turn the feature on.
        updated.isEnabled = true
        commit(updated)
    }

    @objc func trackpadModeChanged(_ sender: NSPopUpButton) {
        guard let mode = selectedMode(sender) else { return }
        var updated = configuration.setting(mode, for: .trackpad)
        updated.isEnabled = true
        commit(updated)
    }

    @objc private func grantAction(_ sender: Any?) {
        onRequestPermission?()
    }

    @objc private func recheckAction(_ sender: Any?) {
        onRecheck?()
    }
}
