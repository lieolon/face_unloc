import AppKit
import CoreGraphics
import Foundation
import notify

/// Отслеживает блокировку экрана, сон дисплея и заставку.
final class SessionMonitor {
    enum Event {
        case locked
        case unlocked
        case lockUIShown
        case displaySlept
        case displayWoke
        case screenSaverStarted
        case screenSaverStopped
    }

    var onEvent: ((Event) -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pollTimer: Timer?
    private(set) var isLocked = SessionMonitor.queryLocked()
    private var lockUIToken: Int32 = NOTIFY_TOKEN_INVALID

    /// Достоверное состояние из WindowServer.
    static func queryLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let b = dict["CGSSessionScreenIsLocked"] as? Bool { return b }
        if let n = dict["CGSSessionScreenIsLocked"] as? NSNumber { return n.boolValue }
        return false
    }

    /// Показан ли интерфейс ввода пароля (а не только заставка/чёрный экран).
    func isLockUIShowing() -> Bool {
        if lockUIToken == NOTIFY_TOKEN_INVALID {
            var t: Int32 = 0
            if notify_register_check("com.apple.sessionagent.screenLockUIIsShowing", &t) == NOTIFY_STATUS_OK { lockUIToken = t }
        }
        guard lockUIToken != NOTIFY_TOKEN_INVALID else { return isLocked }
        var state: UInt64 = 0
        guard notify_get_state(lockUIToken, &state) == NOTIFY_STATUS_OK else { return isLocked }
        return state != 0
    }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        func observe(_ name: String, _ event: Event) {
            let o = dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.handle(event)
            }
            observers.append((dnc, o))
        }
        observe("com.apple.screenIsLocked", .locked)
        observe("com.apple.screenIsUnlocked", .unlocked)
        observe("com.apple.screenLockUIIsShown", .lockUIShown)
        observe("com.apple.screensaver.didstart", .screenSaverStarted)
        observe("com.apple.screensaver.didstop", .screenSaverStopped)

        let wnc = NSWorkspace.shared.notificationCenter
        for (name, ev) in [(NSWorkspace.screensDidSleepNotification, Event.displaySlept),
                           (NSWorkspace.screensDidWakeNotification, .displayWoke),
                           (NSWorkspace.willSleepNotification, .displaySlept),
                           (NSWorkspace.didWakeNotification, .displayWoke)] {
            let o = wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.handle(ev) }
            observers.append((wnc, o))
        }

        // Уведомления иногда теряются — сверяемся с WindowServer раз в секунду.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.reconcile() }
    }

    func stop() {
        for (c, o) in observers { c.removeObserver(o) }
        observers.removeAll()
        pollTimer?.invalidate()
        if lockUIToken != NOTIFY_TOKEN_INVALID { notify_cancel(lockUIToken) }
    }

    private func handle(_ event: Event) {
        switch event {
        case .locked:
            guard !isLocked else { return }
            isLocked = true
        case .unlocked:
            guard isLocked else { return }
            isLocked = false
        default: break
        }
        onEvent?(event)
    }

    private func reconcile() {
        let actual = Self.queryLocked()
        if actual != isLocked { handle(actual ? .locked : .unlocked) }
    }
}
