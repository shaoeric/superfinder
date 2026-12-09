import AppKit
import ApplicationServices
import Foundation
import os

/// Owns the scroll-direction configuration and the global event tap.
///
/// Everything except the tap callback runs on the main thread. The settings are
/// persisted immediately, so the next launch reads exactly what the user chose;
/// the tap is created lazily and survives being switched off (the callback
/// becomes a no-op), which avoids tearing down a CFMachPort while events are in
/// flight.
final class ScrollDirectionService {
    static let shared = ScrollDirectionService()
    static let didChangeNotification = Notification.Name("com.shaobt.superfinder.scrollDirectionDidChange")

    private let log = Logger(subsystem: AppConfig.logSubsystem, category: "scroll")
    private let defaults: UserDefaults
    private let tapState: ScrollTapState
    private var eventTap: ScrollEventTap?
    private var activationObserver: NSObjectProtocol?

    private(set) var configuration: ScrollDirectionConfiguration
    private(set) var status: ScrollDirectionStatus = .disabled

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loaded = ScrollDirectionConfiguration(defaults: defaults)
        configuration = loaded
        tapState = ScrollTapState(loaded)
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Returning from System Settings is when a newly granted
            // Accessibility permission becomes usable.
            self?.refresh()
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func start() {
        // Materialise the effective defaults so the preferences file always
        // reflects what is running; the next launch then cannot disagree.
        configuration.persist(to: defaults)
        log.info(
            "scroll direction start enabled=\(self.configuration.isEnabled, privacy: .public) mouse=\(self.configuration.mouseMode.rawValue, privacy: .public) trackpad=\(self.configuration.trackpadMode.rawValue, privacy: .public)"
        )
        refresh()
    }

    func apply(_ newConfiguration: ScrollDirectionConfiguration) {
        configuration = newConfiguration
        newConfiguration.persist(to: defaults)
        tapState.update(newConfiguration)
        log.info(
            "scroll direction apply enabled=\(newConfiguration.isEnabled, privacy: .public) mouse=\(newConfiguration.mouseMode.rawValue, privacy: .public) trackpad=\(newConfiguration.trackpadMode.rawValue, privacy: .public)"
        )
        refresh()
    }

    func refresh() {
        guard configuration.isEnabled else {
            setStatus(.disabled)
            return
        }
        guard AXIsProcessTrusted() else {
            setStatus(.permissionMissing)
            return
        }
        if let eventTap, eventTap.isReady {
            eventTap.ensureEnabled()
            setStatus(.active)
            return
        }
        if let eventTap, let failure = eventTap.failure {
            setStatus(.failed(failure))
            return
        }
        setStatus(.starting)
        ensureTap()
    }

    func stop() {
        eventTap?.stop()
        eventTap = nil
    }

    private func ensureTap() {
        guard eventTap == nil else { return }
        let tap = ScrollEventTap(state: tapState)
        tap.onReady = { [weak self] in self?.refresh() }
        tap.onFailure = { [weak self] message in
            self?.eventTap = nil
            self?.setStatus(.failed(message))
        }
        eventTap = tap
        tap.start()
    }

    private func setStatus(_ newStatus: ScrollDirectionStatus) {
        guard newStatus != status else { return }
        status = newStatus
        log.info("scroll direction status=\(newStatus.displayName, privacy: .public)")
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
