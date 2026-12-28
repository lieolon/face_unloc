import AppKit
import CoreGraphics
import CoreVideo
import FaceUnlockCore
import Foundation
import QuartzCore

/// Фоновый агент: на экране блокировки включает камеру, узнаёт лицо и вводит пароль.
final class UnlockAgent {
    enum Phase: String {
        case idle, blocked, waitingForIntent, scanning, cameraPaused, injecting, lockedOut
    }

    private(set) var settings: FaceUnlockSettings
    private(set) var state: AgentState
    private(set) var phase: Phase = .idle { didSet { if oldValue != phase { onChange?() } } }
    private(set) var lastMessage = ""
    var onChange: (() -> Void)?

    let monitor = SessionMonitor()
    private let camera = CameraFeed()
    private let injector = PasswordInjector()
    private var pipeline: RecognitionPipeline?
    private var pipelineError: String?
    private var templates: [FaceTemplate] = []

    // Состояние сессии блокировки. `sync` защищает поля, которые трогает очередь кадров.
    private let sync = NSLock()
    private var gate = UnlockGate(origin: .manual, delayEnabled: true)
    private var engine: AuthEngine
    private var processingEnabled = false
    private var lockedAt: CFTimeInterval = 0
    private var lastFaceAt: CFTimeInterval = 0
    private var cooldownUntil: CFTimeInterval = 0
    private var intentWasKey = false
    private var timeline: UnlockTimeline?

    private var intentTimer: Timer?
    private var faceUnlockInFlightUntil: Date?
    private var displayAsleep = false

    init() {
        let s = JSONFileStore.load(FaceUnlockSettings.self, from: FaceUnlockPaths.settingsFile) ?? FaceUnlockSettings()
        settings = s
        state = JSONFileStore.load(AgentState.self, from: FaceUnlockPaths.stateFile) ?? AgentState()
        engine = AuthEngine(config: .init(settings: s))
        camera.onFrame = { [weak self] pb, t in self?.handleFrame(pb, at: t) }
    }

    // MARK: - Публичный API

    func start() {
        reloadTemplates()
        monitor.onEvent = { [weak self] in self?.handle($0) }
        monitor.start()
        if monitor.isLocked { handle(.locked) }
        Log.event("agent-started", ["templates": templates.count, "model": pipeline?.embedder.identifier ?? "none"])
    }

    var hasTemplates: Bool { !templates.isEmpty }
    var hasPassword: Bool { SecretStore.exists(.loginPassword) }
    var modelStatus: String {
        guard let pipeline else { return pipelineError ?? L("модель не загружена", "model not loaded") }
        // Идентификатор вида «FaceEmbedder|w600k_r50|автор» — показываем человеку понятное имя.
        let parts = pipeline.embedder.identifier.split(separator: "|").map(String.init)
        let version = parts.count > 1 ? parts[1] : parts.first ?? "?"
        let known = ["w600k_r50": "ArcFace R50 (InsightFace)"]
        var text = known[version] ?? version
        text += pipeline.embedder.isBundled ? L(" · встроенная", " · built-in") : L(" · своя, из папки Models", " · custom, from the Models folder")
        if pipeline.antiSpoof != nil { text += L(" · защита от подделки (PAD)", " · anti-spoofing (PAD)") }
        return text
    }
    var templateList: [FaceTemplate] { templates }
    var isModelLoaded: Bool { pipeline != nil }
    var embedderIdentifier: String? { pipeline?.embedder.identifier }

    func update(settings new: FaceUnlockSettings) {
        var s = new
        s.sanitize()
        settings = s
        try? JSONFileStore.save(s, to: FaceUnlockPaths.settingsFile)
        sync.lock()
        engine = AuthEngine(config: .init(settings: s))
        sync.unlock()
        pipelineQueueSync { pipeline?.update(settings: s, templates: templates) }
        onChange?()
    }

    func reloadTemplates() {
        do {
            templates = try TemplateRepository.load().faces
        } catch {
            templates = []
            Log.error("templates load failed: \(error)")
        }
        if pipeline == nil {
            do {
                pipeline = try RecognitionPipeline(settings: settings, templates: templates)
                pipelineError = nil
            } catch {
                pipelineError = "\(error)"
                Log.error("pipeline init failed: \(error)")
            }
        } else {
            pipelineQueueSync { pipeline?.update(settings: settings, templates: templates) }
        }
        onChange?()
    }

    /// Новый пайплайн для окон регистрации/теста (свой экземпляр — у агента своё состояние живости).
    func makePipeline() throws -> RecognitionPipeline {
        try RecognitionPipeline(settings: settings, templates: templates)
    }

    func resetLockout() {
        state.lockedOut = false
        state.failedAttempts = 0
        saveState()
        onChange?()
    }

    var blockReason: UnlockPolicy.Block? {
        UnlockPolicy.block(settings: settings, state: state, hasTemplates: hasTemplates && pipeline != nil, hasPassword: hasPassword, now: Date())
    }

    // MARK: - События сессии

    private func handle(_ event: SessionMonitor.Event) {
        switch event {
        case .locked:
            beginLockSession()
        case .unlocked:
            endLockSession()
        case .displaySlept, .screenSaverStarted:
            displayAsleep = event == .displaySlept
            if monitor.isLocked { pauseCamera(reason: "display-sleep") }
        case .displayWoke, .screenSaverStopped, .lockUIShown:
            displayAsleep = false
            guard monitor.isLocked else { return }
            if event != .lockUIShown {
                sync.lock(); gate.noteWake(); sync.unlock()
            }
            resumeCameraIfNeeded()
        }
    }

    private func beginLockSession() {
        sync.lock()
        gate = UnlockGate(origin: .manual, delayEnabled: settings.delayUnlockAfterManualLock)
        engine = AuthEngine(config: .init(settings: settings))
        lockedAt = CACurrentMediaTime()
        lastFaceAt = lockedAt
        cooldownUntil = 0
        intentWasKey = false
        sync.unlock()
        pipelineQueueSync { pipeline?.resetLiveness() }

        if let block = blockReason {
            phase = block == .lockedOut ? .lockedOut : .blocked
            Log.event("lock-session-blocked", ["reason": "\(block)"])
            return
        }
        guard PasswordInjector.isAccessibilityTrusted else {
            phase = .blocked
            Log.event("lock-session-blocked", ["reason": "accessibility"])
            return
        }
        Log.event("lock-session-start")
        startIntentTimer()
        if !displayAsleep { startCamera() }
    }

    private func endLockSession() {
        intentTimer?.invalidate()
        intentTimer = nil
        stopCamera(reason: "unlocked")
        let now = Date()
        if let until = faceUnlockInFlightUntil, now <= until {
            UnlockPolicy.registerFaceUnlock(&state, now: now)
            Log.event("unlocked-by-face")
        } else {
            UnlockPolicy.registerManualUnlock(&state, now: now)
            Log.event("unlocked-manually")
        }
        faceUnlockInFlightUntil = nil
        saveState()
        phase = .idle
    }

    // MARK: - Камера

    private func startCamera() {
        sync.lock(); processingEnabled = true; lastFaceAt = CACurrentMediaTime()
        // Старт могут запросить дважды подряд (пробуждение дисплея и системы) — отсчёт ведём от первого.
        let isFirstRequest = timeline == nil
        if isFirstRequest { timeline = UnlockTimeline(startedAt: lastFaceAt) }
        sync.unlock()
        if isFirstRequest {
            // Камера включается больше секунды — за это время успеваем прогреть модели.
            warmUpQueue.async { [weak self] in
                guard let self else { return }
                self.pipelineQueueSync { self.pipeline?.warmUp() }
                self.markStage(.modelReady)
            }
        }
        camera.start(allowExternal: settings.allowExternalCameras) { [weak self] err in
            if err == nil { self?.markStage(.cameraStarted) }
            DispatchQueue.main.async {
                guard let self else { return }
                if let err {
                    // Следующее включение — новая попытка: свой отсчёт и свой прогрев.
                    self.sync.lock(); self.timeline = nil; self.sync.unlock()
                    self.lastMessage = "\(err)"
                    self.phase = .blocked
                    Log.event("camera-error", ["error": "\(err)"])
                } else {
                    self.sync.lock(); let armed = self.gate.isArmed; self.sync.unlock()
                    self.phase = armed ? .scanning : .waitingForIntent
                }
            }
        }
    }

    private func stopCamera(reason: String) {
        sync.lock()
        processingEnabled = false
        let finished = timeline
        timeline = nil
        sync.unlock()
        camera.stop()
        if let finished {
            var fields = finished.fields(endedAt: CACurrentMediaTime())
            fields["reason"] = reason
            Log.event("unlock-timing", fields)
        }
    }

    private func markStage(_ stage: UnlockTimeline.Stage) {
        let t = CACurrentMediaTime()
        sync.lock(); timeline?.mark(stage, at: t); sync.unlock()
    }

    private func pauseCamera(reason: String) {
        guard camera.isRunning || phase == .scanning || phase == .waitingForIntent else { return }
        stopCamera(reason: reason)
        phase = .cameraPaused
        Log.event("camera-paused", ["reason": reason])
    }

    private func resumeCameraIfNeeded() {
        guard monitor.isLocked, !displayAsleep, blockReason == nil, phase != .injecting else { return }
        if !camera.isRunning || phase == .cameraPaused { startCamera() }
    }

    /// Нажатие клавиши/клик после блокировки = намерение разблокировать; также будит камеру после таймаута.
    private func startIntentTimer() {
        intentTimer?.invalidate()
        intentTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.monitor.isLocked else { return }
            let sinceLock = CACurrentMediaTime() - self.lockedAt
            let key = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
            let click = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown)
            // Небольшой запас: сочетание клавиш блокировки (Ctrl+Cmd+Q) само является keyDown.
            if min(key, click) < sinceLock - 0.8 {
                self.sync.lock()
                let wasArmed = self.gate.isArmed
                self.gate.noteUserInput()
                if !wasArmed { self.intentWasKey = key <= click }
                self.sync.unlock()
                if self.phase == .cameraPaused || self.phase == .waitingForIntent {
                    self.resumeCameraIfNeeded()
                }
            }
            // Таймаут простоя камеры без лица.
            self.sync.lock()
            let idle = CACurrentMediaTime() - self.lastFaceAt
            self.sync.unlock()
            if self.camera.isRunning, idle > self.settings.idleCameraTimeoutSeconds {
                self.pauseCamera(reason: "idle-timeout")
                // Следующее нажатие клавиши снова включит камеру.
                self.lockedAt = CACurrentMediaTime()
            }
        }
    }

    // MARK: - Кадры (очередь камеры)

    private let pipelineLock = NSLock()
    private let warmUpQueue = DispatchQueue(label: "com.lielon.FaceUnlock.warmup", qos: .userInitiated)
    private func pipelineQueueSync(_ body: () -> Void) {
        pipelineLock.lock(); body(); pipelineLock.unlock()
    }

    private func handleFrame(_ pb: CVPixelBuffer, at t: CFTimeInterval) {
        sync.lock()
        timeline?.mark(.firstFrame, at: t)
        let enabled = processingEnabled && t >= cooldownUntil
        sync.unlock()
        guard enabled else { return }

        pipelineLock.lock()
        guard let pipeline else { pipelineLock.unlock(); return }
        let report = pipeline.process(pb)
        pipelineLock.unlock()

        let facePresent = report.faceCount > 0
        let done = CACurrentMediaTime()
        sync.lock()
        timeline?.noteFrame(kind: report.status.logName, elapsedMs: report.elapsedMs)
        if facePresent { timeline?.mark(.firstFace, at: done) }
        if report.status == .analyzed { timeline?.mark(.firstGoodFrame, at: done) }
        if facePresent { lastFaceAt = t }
        let armed = gate.noteFrame(facePresent: facePresent, at: t)
        if armed { timeline?.mark(.gateOpen, at: done) }
        var decision: AuthDecision?
        if armed, report.status == .analyzed {
            decision = engine.process(FrameEvidence(scores: report.scores, padLiveScore: report.padLiveScore, liveness: report.liveness, timestamp: t))
            switch decision {
            case .pending(let why) where why.hasPrefix("waiting-"): timeline?.mark(.quorum, at: done)
            case .unlock: timeline?.mark(.quorum, at: done); timeline?.mark(.matched, at: done)
            default: break
            }
        }
        let clearOne = intentWasKey
        sync.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.monitor.isLocked else { return }
            if armed && self.phase == .waitingForIntent { self.phase = .scanning }
            if let decision { self.handle(decision, clearOneCharacter: clearOne) }
        }
    }

    private func handle(_ decision: AuthDecision, clearOneCharacter: Bool) {
        switch decision {
        case .pending:
            return
        case .unlock(let faceID, let score):
            guard phase != .injecting else { return }
            phase = .injecting
            sync.lock(); processingEnabled = false; sync.unlock()
            let name = templates.first { $0.id == faceID }?.name ?? "?"
            Log.event("face-matched", ["face": name, "score": (score * 1000).rounded() / 1000])
            faceUnlockInFlightUntil = Date().addingTimeInterval(8)
            injector.interKeyDelay = settings.interKeyDelayMs / 1000
            injector.submit(clearOneCharacter: clearOneCharacter, isLockUIShowing: { [monitor] in monitor.isLockUIShowing() }) { [weak self] outcome in
                guard let self else { return }
                Log.event("inject", ["outcome": "\(outcome)"])
                if outcome == .submitted {
                    self.markStage(.typed)
                    // Если через 4 с экран всё ещё заблокирован — пароль, вероятно, устарел (сменили пароль macOS).
                    // Не повторяем, чтобы не копить неудачные входы в системе.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                        guard let self, self.monitor.isLocked, self.phase == .injecting else { return }
                        self.faceUnlockInFlightUntil = nil
                        self.lastMessage = L("пароль не подошёл — обновите его в настройках", "password was rejected — update it in settings")
                        self.stopCamera(reason: "password-rejected")
                        self.phase = .blocked
                        Log.event("password-rejected")
                    }
                }
                if case .aborted(let why) = outcome {
                    self.faceUnlockInFlightUntil = nil
                    self.lastMessage = why
                    if why == "user-typing" || why == "field-not-empty" {
                        // Пользователь вводит пароль сам — не мешаем до конца этой блокировки.
                        self.stopCamera(reason: why)
                        self.phase = .blocked
                    } else if self.monitor.isLocked {
                        self.sync.lock()
                        self.cooldownUntil = CACurrentMediaTime() + 1.0
                        self.processingEnabled = true
                        self.engine.reset()
                        self.sync.unlock()
                        self.phase = .scanning
                    }
                }
            }
        case .noMatch(let best):
            registerFailure(kind: "no-match", detail: String(format: "%.3f", best))
        case .spoofSuspected(let reason):
            registerFailure(kind: "spoof", detail: reason)
        }
    }

    private func registerFailure(kind: String, detail: String) {
        UnlockPolicy.registerFailure(&state, settings: settings)
        saveState()
        Log.event("attempt-failed", ["kind": kind, "detail": detail, "failed": state.failedAttempts])
        if state.lockedOut {
            stopCamera(reason: "locked-out")
            phase = .lockedOut
            Log.event("locked-out")
        } else {
            sync.lock()
            cooldownUntil = CACurrentMediaTime() + 1.5
            sync.unlock()
            pipelineQueueSync { pipeline?.resetLiveness() }
            NSSound(named: "Basso")?.play()
        }
    }

    private func saveState() {
        try? JSONFileStore.save(state, to: FaceUnlockPaths.stateFile)
    }

    // MARK: - Статус для CLI/меню

    func statusDictionary() -> [String: Any] {
        [
            "phase": phase.rawValue,
            "locked": monitor.isLocked,
            "accessibilityTrusted": PasswordInjector.isAccessibilityTrusted,
            "cameraAuthorized": CameraFeed.authorization == .authorized,
            "camera": CameraFeed.selectDevice(allowExternal: settings.allowExternalCameras)?.localizedName ?? NSNull(),
            "camerasVisible": CameraFeed.availableDeviceNames(),
            "enrolledFaces": templates.map(\.name),
            "passwordStored": hasPassword,
            "model": pipeline?.embedder.identifier ?? NSNull(),
            "modelError": pipelineError ?? NSNull(),
            "antiSpoofModel": pipeline?.antiSpoof != nil,
            "failedAttempts": state.failedAttempts,
            "lockedOut": state.lockedOut,
            "totalFaceUnlocks": state.totalFaceUnlocks,
            "blockReason": blockReason.map { "\($0)" } ?? NSNull(),
        ]
    }
}
