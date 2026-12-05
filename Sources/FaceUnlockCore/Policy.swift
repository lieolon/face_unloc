import Foundation

/// Почему экран оказался заблокирован / как пользователь вернулся к нему.
public enum LockOrigin: String, Codable, Sendable {
    /// Ручная блокировка (Ctrl+Cmd+Q, горячий угол, меню) — пользователь скорее всего ещё сидит перед Mac.
    case manual
    /// Выход из сна / заставки / пробуждение дисплея — само пробуждение и есть намерение разблокировать.
    case wake
}

/// «Шлюз» после блокировки: не даёт сразу же разблокировать Mac, который пользователь только что
/// заблокировал, сидя перед ним. Разблокировка разрешается, если:
///  A. лица не было ≥ `absenceThreshold` секунд, потом оно появилось («ушёл и вернулся»);
///  B. после блокировки была нажата клавиша или кнопка мыши;
///  C. блокировка/показ экрана пришли из сна или заставки.
public struct UnlockGate: Sendable {
    public enum State: Equatable, Sendable {
        case waitingForIntent
        case armed(reason: String)
    }

    public var absenceThreshold: TimeInterval = 1.5
    public private(set) var state: State
    private var absenceStartedAt: TimeInterval?
    private var sawLongAbsence = false

    public init(origin: LockOrigin, delayEnabled: Bool) {
        if !delayEnabled {
            state = .armed(reason: "delay-disabled")
        } else if origin == .wake {
            state = .armed(reason: "wake")
        } else {
            state = .waitingForIntent
        }
    }

    public var isArmed: Bool { if case .armed = state { return true } else { return false } }

    public mutating func noteWake() { state = .armed(reason: "wake") }
    public mutating func noteUserInput() { if !isArmed { state = .armed(reason: "input") } }

    /// Вызывается на каждом кадре. Возвращает `true`, если шлюз открыт.
    public mutating func noteFrame(facePresent: Bool, at t: TimeInterval) -> Bool {
        if isArmed { return true }
        if facePresent {
            if let start = absenceStartedAt, t - start >= absenceThreshold { sawLongAbsence = true }
            absenceStartedAt = nil
            if sawLongAbsence { state = .armed(reason: "returned") }
        } else if absenceStartedAt == nil {
            absenceStartedAt = t
        } else if let start = absenceStartedAt, t - start >= absenceThreshold {
            sawLongAbsence = true
        }
        return isArmed
    }
}

/// Состояние, которое переживает перезапуск агента (не секретное).
public struct AgentState: Codable, Equatable, Sendable {
    public var failedAttempts = 0
    public var lockedOut = false
    public var lastManualUnlockAt: Date?
    public var lastFaceUnlockAt: Date?
    public var totalFaceUnlocks = 0
    public init() {}
}

/// Политика блокировки после ошибок и повторной аутентификации паролем.
public enum UnlockPolicy {
    public enum Block: Equatable, Sendable {
        case disabled
        case lockedOut
        case reauthRequired
        case noTemplates
        case noPassword
    }

    public static func block(settings: FaceUnlockSettings, state: AgentState, hasTemplates: Bool, hasPassword: Bool, now: Date) -> Block? {
        if !settings.enabled { return .disabled }
        if !hasTemplates { return .noTemplates }
        if !hasPassword { return .noPassword }
        if state.lockedOut { return .lockedOut }
        if settings.reauthIntervalSeconds > 0 {
            // Без отметки о ручном входе (например, сразу после установки) — требуем пароль.
            guard let manual = state.lastManualUnlockAt else { return .reauthRequired }
            if now.timeIntervalSince(manual) > settings.reauthIntervalSeconds { return .reauthRequired }
        }
        return nil
    }

    public static func registerFailure(_ state: inout AgentState, settings: FaceUnlockSettings) {
        state.failedAttempts += 1
        if state.failedAttempts >= settings.maxFailedAttempts { state.lockedOut = true }
    }

    public static func registerFaceUnlock(_ state: inout AgentState, now: Date) {
        state.failedAttempts = 0
        state.lastFaceUnlockAt = now
        state.totalFaceUnlocks += 1
    }

    /// Ручная разблокировка (паролем/Touch ID) сбрасывает счётчик и блокировку.
    public static func registerManualUnlock(_ state: inout AgentState, now: Date) {
        state.failedAttempts = 0
        state.lockedOut = false
        state.lastManualUnlockAt = now
    }
}
