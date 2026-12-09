import CoreGraphics
import Foundation

/// Which physical input produced a scroll event.
///
/// macOS has a single "natural scrolling" switch that applies to a wheel mouse
/// and a trackpad alike, even though the two gestures are opposite. SuperFinder
/// classifies each event so the two can be configured independently.
enum ScrollDevice: String, CaseIterable {
    case mouse
    case trackpad

    var displayName: String {
        switch self {
        case .mouse: return "鼠标滚轮"
        case .trackpad: return "触控板"
        }
    }

    /// A trackpad and a Magic Mouse report continuous (pixel-precise) deltas;
    /// a wheel mouse reports line deltas. This is the same distinction macOS
    /// uses to decide whether scrolling should be smooth.
    static func device(isContinuous: Bool) -> ScrollDevice {
        isContinuous ? .trackpad : .mouse
    }
}

/// The page direction produced by a physical gesture.
enum ScrollDirectionMode: String, CaseIterable {
    /// Leave the event exactly as macOS delivered it.
    case system
    /// The viewport moves with the wheel / against the fingers (Windows mouse).
    case classic
    /// The content follows the fingers (macOS / Windows touchpad default).
    case natural

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .classic: return "经典（Windows）"
        case .natural: return "自然（跟手）"
        }
    }

    /// One-line explanation of what the mode does for a specific device.
    func detail(for device: ScrollDevice) -> String {
        switch (self, device) {
        case (.system, _):
            return "使用 macOS「自然滚动」的当前设置"
        case (.classic, .mouse):
            return "滚轮向下 = 页面向下"
        case (.classic, .trackpad):
            return "双指下滑 = 页面向下"
        case (.natural, .mouse):
            return "滚轮向上 = 页面向下"
        case (.natural, .trackpad):
            return "双指上滑 = 页面向下（内容跟手）"
        }
    }
}

/// Persisted, per-device scroll direction settings.
struct ScrollDirectionConfiguration: Equatable {
    static let enabledKey = "scrollDirection.enabled"
    static let mouseKey = "scrollDirection.mouse"
    static let trackpadKey = "scrollDirection.trackpad"

    /// The Windows-style setup most switchers want: a wheel mouse scrolls the
    /// page in the same direction as the wheel, while the trackpad keeps the
    /// content-follows-fingers direction it already has.
    static let standard = ScrollDirectionConfiguration(
        isEnabled: true,
        mouseMode: .classic,
        trackpadMode: .natural
    )

    var isEnabled: Bool
    var mouseMode: ScrollDirectionMode
    var trackpadMode: ScrollDirectionMode

    init(isEnabled: Bool, mouseMode: ScrollDirectionMode, trackpadMode: ScrollDirectionMode) {
        self.isEnabled = isEnabled
        self.mouseMode = mouseMode
        self.trackpadMode = trackpadMode
    }

    /// A missing key means "never configured": enable the feature with the
    /// Windows-style defaults. An explicitly stored `false` stays disabled.
    init(defaults: UserDefaults) {
        if let stored = defaults.object(forKey: Self.enabledKey) as? Bool {
            isEnabled = stored
        } else {
            isEnabled = true
        }
        mouseMode = Self.mode(forKey: Self.mouseKey, defaults: defaults) ?? .classic
        trackpadMode = Self.mode(forKey: Self.trackpadKey, defaults: defaults) ?? .natural
    }

    func persist(to defaults: UserDefaults) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(mouseMode.rawValue, forKey: Self.mouseKey)
        defaults.set(trackpadMode.rawValue, forKey: Self.trackpadKey)
    }

    func mode(for device: ScrollDevice) -> ScrollDirectionMode {
        switch device {
        case .mouse: return mouseMode
        case .trackpad: return trackpadMode
        }
    }

    func setting(_ mode: ScrollDirectionMode, for device: ScrollDevice) -> ScrollDirectionConfiguration {
        var copy = self
        switch device {
        case .mouse: copy.mouseMode = mode
        case .trackpad: copy.trackpadMode = mode
        }
        return copy
    }

    private static func mode(forKey key: String, defaults: UserDefaults) -> ScrollDirectionMode? {
        guard let raw = defaults.string(forKey: key) else { return nil }
        return ScrollDirectionMode(rawValue: raw)
    }
}

/// Decides whether an event must be inverted.
///
/// `systemInverted` is `NSEvent.isDirectionInvertedFromDevice`: true when macOS
/// already flipped the event for natural scrolling. The modes describe the
/// final page direction, so "classic" has to undo natural scrolling and
/// "natural" has to undo classic scrolling. That keeps the setting absolute
/// even when the macOS switch changes later.
enum ScrollDirectionPolicy {
    static func needsInversion(mode: ScrollDirectionMode, systemInverted: Bool) -> Bool {
        switch mode {
        case .system:
            return false
        case .classic:
            return systemInverted
        case .natural:
            return !systemInverted
        }
    }

    static func needsInversion(
        configuration: ScrollDirectionConfiguration,
        device: ScrollDevice,
        systemInverted: Bool
    ) -> Bool {
        guard configuration.isEnabled else { return false }
        return needsInversion(mode: configuration.mode(for: device), systemInverted: systemInverted)
    }

    /// The delta the app would see if macOS's natural-scrolling switch were
    /// off. Used by the pinned image to keep its zoom direction physical after
    /// the global tap flipped an event.
    static func physicalDelta(_ delta: CGFloat, wasInverted: Bool) -> CGFloat {
        wasInverted ? -delta : delta
    }
}

/// Whether the global tap is working, for the settings UI.
enum ScrollDirectionStatus: Equatable {
    case disabled
    case starting
    case active
    case permissionMissing
    case failed(String)

    var displayName: String {
        switch self {
        case .disabled: return "已关闭"
        case .starting: return "正在启动…"
        case .active: return "已生效（全系统）"
        case .permissionMissing: return "需要「辅助功能」权限"
        case .failed(let reason): return "启动失败：\(reason)"
        }
    }

    var needsPermission: Bool {
        switch self {
        case .permissionMissing: return true
        default: return false
        }
    }

    var isFailure: Bool {
        switch self {
        case .failed: return true
        default: return false
        }
    }
}
