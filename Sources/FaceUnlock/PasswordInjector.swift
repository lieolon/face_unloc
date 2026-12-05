import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import FaceUnlockCore
import Foundation
import QuartzCore
import Security

/// Вводит пароль входа в поле экрана блокировки — только после серии проверок, что поле в фокусе
/// действительно принадлежит системному loginwindow и пустое.
final class PasswordInjector {
    enum Outcome: Equatable {
        case submitted
        case aborted(String)
    }

    private let queue = DispatchQueue(label: "com.lielon.FaceUnlock.injector", qos: .userInteractive)
    var interKeyDelay: TimeInterval = 0.012
    var preReturnDelay: TimeInterval = 0.06

    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    static func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// - Parameters:
    ///   - clearOneCharacter: пользователь нажал клавишу как «намерение разблокировать» — эта буква
    ///     могла попасть в поле, стираем её одним Delete.
    ///   - isLockUIShowing: проверка, что виден интерфейс ввода пароля.
    func submit(clearOneCharacter: Bool, isLockUIShowing: @escaping () -> Bool, completion: @escaping (Outcome) -> Void) {
        queue.async { [self] in
            let outcome = perform(clearOneCharacter: clearOneCharacter, isLockUIShowing: isLockUIShowing)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func perform(clearOneCharacter: Bool, isLockUIShowing: () -> Bool) -> Outcome {
        guard Self.isAccessibilityTrusted else { return .aborted("accessibility-not-trusted") }
        guard SessionMonitor.queryLocked() else { return .aborted("not-locked") }

        // 1. Заставка/погасший экран: будим «безопасным» Shift (символ не вводится) и ждём поле пароля.
        if !isLockUIShowing() {
            postShiftTap()
            let deadline = CACurrentMediaTime() + 1.5
            var nudged = false
            while !isLockUIShowing() {
                if CACurrentMediaTime() > deadline { return .aborted("lock-ui-not-shown") }
                if !nudged && CACurrentMediaTime() > deadline - 1.3 { nudgeMouse(); nudged = true }
                Thread.sleep(forTimeInterval: 0.015)
            }
            Thread.sleep(forTimeInterval: 0.3) // loginwindow очищает поле асинхронно после показа
        }

        // 2. Ждём, пока отпустят модификаторы (иначе Cmd+буква вместо буквы).
        let modDeadline = CACurrentMediaTime() + 0.6
        while !Self.heldModifiers().isEmpty {
            if CACurrentMediaTime() > modDeadline { return .aborted("modifiers-held") }
            Thread.sleep(forTimeInterval: 0.015)
        }

        // 3. Пользователь прямо сейчас печатает — не мешаем.
        let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        if !clearOneCharacter && sinceKey < 0.4 { return .aborted("user-typing") }

        // 4. Проверяем элемент в фокусе.
        let field: AXUIElement
        switch Self.verifiedPasswordField(maxExistingCharacters: clearOneCharacter ? 1 : 0) {
        case .success(let el): field = el
        case .failure(let reason): return .aborted(reason.message)
        }

        // 5. Только теперь достаём пароль из Keychain.
        let data: Data
        do {
            guard let d = try SecretStore.load(.loginPassword) else { return .aborted("no-password") }
            data = d
        } catch {
            return .aborted("keychain: \(error)")
        }
        var bytes = data
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        guard var chunks = KeystrokePlan.utf16Chunks(fromUTF8: bytes) else { return .aborted("password-format") }
        defer { KeystrokePlan.wipe(&chunks) }

        if clearOneCharacter {
            postKey(CGKeyCode(kVK_Delete))
            Thread.sleep(forTimeInterval: 0.035)
        }

        // 6. Посимвольный ввод с проверкой, что фокус не ушёл и экран всё ещё заблокирован.
        for i in chunks.indices {
            if i % 4 == 0 {
                guard SessionMonitor.queryLocked() else { return .aborted("unlocked-during-typing") }
                guard Self.focusedElement().map({ CFEqual($0, field) }) == true else { return .aborted("focus-changed") }
            }
            guard postUnicode(&chunks[i]) else { return .aborted("event-failed") }
            Thread.sleep(forTimeInterval: interKeyDelay)
        }
        Thread.sleep(forTimeInterval: preReturnDelay)
        guard Self.focusedElement().map({ CFEqual($0, field) }) == true else { return .aborted("focus-changed") }
        postKey(CGKeyCode(kVK_Return))
        return .submitted
    }

    // MARK: - Проверка поля

    struct FieldError: Error { let message: String }

    static func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.35)
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &ref) != .success || ref == nil {
            var app: CFTypeRef?
            guard AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &app) == .success,
                  let app, CFGetTypeID(app) == AXUIElementGetTypeID() else { return nil }
            let appEl = app as! AXUIElement
            AXUIElementSetMessagingTimeout(appEl, 0.35)
            guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &ref) == .success else { return nil }
        }
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.35)
        return el
    }

    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    static func verifiedPasswordField(maxExistingCharacters: Int) -> Result<AXUIElement, FieldError> {
        guard let el = focusedElement() else { return .failure(FieldError(message: "no-focused-element")) }
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success, isAppleLoginWindow(pid: pid) else {
            return .failure(FieldError(message: "focus-not-loginwindow"))
        }
        let role = attribute(el, kAXRoleAttribute) as? String
        let subrole = attribute(el, kAXSubroleAttribute) as? String
        guard role == (kAXTextFieldRole as String), subrole == (kAXSecureTextFieldSubrole as String) else {
            return .failure(FieldError(message: "focus-not-secure-field(\(role ?? "-")/\(subrole ?? "-"))"))
        }
        // Длина содержимого: защищённое поле обычно отдаёт маскированную строку или число символов.
        var existing: Int?
        if let n = attribute(el, kAXNumberOfCharactersAttribute) as? NSNumber { existing = n.intValue }
        else if let s = attribute(el, kAXValueAttribute) as? String { existing = s.count }
        if let existing, existing > maxExistingCharacters {
            return .failure(FieldError(message: "field-not-empty"))
        }
        return .success(el)
    }

    private static let loginWindowRequirement: SecRequirement? = {
        var req: SecRequirement?
        let expr = "anchor apple and identifier \"com.apple.loginwindow\"" as CFString
        return SecRequirementCreateWithString(expr, [], &req) == errSecSuccess ? req : nil
    }()

    /// Проверка подписи процесса: это именно системный loginwindow, подписанный Apple.
    static func isAppleLoginWindow(pid: pid_t) -> Bool {
        guard pid > 0, let req = loginWindowRequirement else { return false }
        var code: SecCode?
        let attrs = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], req) == errSecSuccess
    }

    static func heldModifiers() -> CGEventFlags {
        CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
    }

    // MARK: - События клавиатуры

    /// Отдельный источник событий: состояние реальных модификаторов на него не влияет.
    private func source() -> CGEventSource? {
        let s = CGEventSource(stateID: .privateState)
        if let s, s.keyboardType == 0, let hid = CGEventSource(stateID: .hidSystemState) {
            s.keyboardType = hid.keyboardType
        }
        return s
    }

    private func postUnicode(_ units: inout [UInt16]) -> Bool {
        let src = source()
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) else { return false }
        down.flags = []
        up.flags = []
        units.withUnsafeMutableBufferPointer { buf in
            down.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
            up.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
        }
        down.post(tap: .cghidEventTap)
        usleep(3_000)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func postKey(_ code: CGKeyCode) {
        let src = source()
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        down.flags = []
        up.flags = []
        down.post(tap: .cghidEventTap)
        usleep(10_000)
        up.post(tap: .cghidEventTap)
    }

    /// Shift как «флаг»: будит дисплей/убирает заставку, но не вводит символов.
    private func postShiftTap() {
        let src = source()
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Shift), keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Shift), keyDown: false) else { return }
        down.type = .flagsChanged
        down.flags = .maskShift
        up.type = .flagsChanged
        up.flags = []
        down.post(tap: .cghidEventTap)
        usleep(20_000)
        up.post(tap: .cghidEventTap)
    }

    private func nudgeMouse() {
        let loc = CGEvent(source: nil)?.location ?? .zero
        for dx in [1.0, -1.0] {
            CGEvent(mouseEventSource: source(), mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: loc.x + dx, y: loc.y), mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(10_000)
        }
    }
}
