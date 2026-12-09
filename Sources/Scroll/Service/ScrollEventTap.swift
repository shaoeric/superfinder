import AppKit
import CoreGraphics
import Foundation
import os

/// Lock-protected copy of the settings that the tap thread reads for every
/// event. The UI updates it; nothing else is shared with the tap.
final class ScrollTapState {
    private let lock = NSLock()
    private var configuration: ScrollDirectionConfiguration

    init(_ configuration: ScrollDirectionConfiguration) {
        self.configuration = configuration
    }

    func update(_ configuration: ScrollDirectionConfiguration) {
        lock.lock()
        self.configuration = configuration
        lock.unlock()
    }

    func snapshot() -> ScrollDirectionConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }
}

/// The global scroll event tap.
///
/// It lives on its own thread and run loop so a busy main thread (a Finder
/// move, a screenshot overlay) can never stall scrolling system-wide. The tap
/// only ever rewrites four fields on an existing event; it never creates or
/// re-encodes events.
final class ScrollEventTap {
    private let log = Logger(subsystem: AppConfig.logSubsystem, category: "scroll")
    private let state: ScrollTapState
    private let lock = NSLock()
    private var ready = false
    private var failureMessage: String?
    private var tapPort: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?

    var onReady: (() -> Void)?
    var onFailure: ((String) -> Void)?

    init(state: ScrollTapState) {
        self.state = state
    }

    var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready
    }

    var failure: String? {
        lock.lock()
        defer { lock.unlock() }
        return failureMessage
    }

    func start() {
        lock.lock()
        if thread != nil {
            lock.unlock()
            return
        }
        let worker = Thread { [weak self] in self?.run() }
        worker.name = "com.shaobt.superfinder.scroll-tap"
        worker.qualityOfService = .userInteractive
        thread = worker
        lock.unlock()
        worker.start()
    }

    func stop() {
        lock.lock()
        let port = tapPort
        let loop = runLoop
        lock.unlock()
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
        }
        if let loop {
            CFRunLoopStop(loop)
        }
    }

    private func run() {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: scrollTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            finish(failure: "无法创建滚动事件监听（需要「辅助功能」权限）")
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let loop = CFRunLoopGetCurrent()
        lock.lock()
        tapPort = port
        runLoop = loop
        lock.unlock()

        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        lock.lock()
        ready = true
        lock.unlock()
        log.info("scroll tap installed")
        DispatchQueue.main.async { [weak self] in self?.onReady?() }
        CFRunLoopRun()
    }

    private func finish(failure message: String) {
        lock.lock()
        failureMessage = message
        lock.unlock()
        log.error("scroll tap failed: \(message, privacy: .public)")
        DispatchQueue.main.async { [weak self] in self?.onFailure?(message) }
    }

    fileprivate func handle(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let configuration = state.snapshot()
        guard configuration.isEnabled else { return Unmanaged.passUnretained(event) }

        let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let device = ScrollDevice.device(isContinuous: continuous)
        // macOS has already applied the system "natural scrolling" switch at
        // this point. The flag tells us which way the event currently points,
        // so the configured mode can produce an absolute page direction.
        let systemInverted = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice ?? false
        guard ScrollDirectionPolicy.needsInversion(
            configuration: configuration,
            device: device,
            systemInverted: systemInverted
        ) else {
            return Unmanaged.passUnretained(event)
        }

        ScrollEventInverter.invert(event)
        ScrollHIDEventInverter.invert(event)
        ScrollFlipJournal.shared.record(timestamp: event.timestamp)
        return Unmanaged.passUnretained(event)
    }

    fileprivate func reenable() {
        lock.lock()
        let port = tapPort
        lock.unlock()
        if let port {
            CGEvent.tapEnable(tap: port, enable: true)
            log.info("scroll tap re-enabled after a timeout")
        }
    }

    /// macOS disables a tap when Accessibility is revoked and does not turn it
    /// back on by itself. Called on refresh so re-granting the permission in
    /// System Settings starts working as soon as the user returns.
    func ensureEnabled() {
        lock.lock()
        let port = tapPort
        lock.unlock()
        guard let port else { return }
        if !CGEvent.tapIsEnabled(tap: port) {
            CGEvent.tapEnable(tap: port, enable: true)
            log.info("scroll tap enabled again after the permission changed")
        }
    }
}

/// The C callback must not capture anything; the tap object travels in the
/// userInfo pointer.
private func scrollTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<ScrollEventTap>.fromOpaque(userInfo).takeUnretainedValue()

    // Timeout/user-input notifications are control messages, not scroll
    // events. Re-enable the tap so one slow callback cannot silence it until
    // the next launch.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        tap.reenable()
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    return tap.handle(event)
}
