import AVFoundation
import AppKit
import Combine
import FaceUnlockCore
import Foundation
import OpenDirectory
import QuartzCore
import ServiceManagement

/// Общая логика окон: регистрация лица, тест, пароль, системные разрешения.
@MainActor
final class AppModel: ObservableObject {
    let agent: UnlockAgent
    @Published var settings: FaceUnlockSettings
    @Published var refreshTick = 0

    init(agent: UnlockAgent) {
        self.agent = agent
        settings = agent.settings
        agent.onChange = { [weak self] in
            Task { @MainActor in self?.refreshTick += 1 }
        }
    }

    func save(_ s: FaceUnlockSettings) {
        agent.update(settings: s)
        settings = agent.settings
    }

    // MARK: Разрешения и автозапуск

    var cameraAuthorized: Bool { CameraFeed.authorization == .authorized }
    var accessibilityTrusted: Bool { PasswordInjector.isAccessibilityTrusted }

    func requestCamera() {
        Task {
            if CameraFeed.authorization == .notDetermined {
                _ = await CameraFeed.requestAccess()
            } else {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
            }
            refreshTick += 1
        }
    }

    private var lastPermissions: (Bool, Bool, Bool)?

    /// Перерисовывает окно только если что-то из разрешений реально изменилось.
    func refreshPermissions() {
        let now = (accessibilityTrusted, cameraAuthorized, loginItemEnabled)
        if lastPermissions.map({ $0 != now }) ?? true {
            if let last = lastPermissions, !last.0 && now.0 { Log.event("accessibility-granted") }
            lastPermissions = now
            refreshTick += 1
        }
    }

    /// Перезапуск приложения (нужен, когда macOS не применяет «Универсальный доступ» к уже запущенному процессу).
    func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }

    func requestAccessibility() {
        PasswordInjector.promptAccessibility()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    var loginItemEnabled: Bool { SMAppService.mainApp.status == .enabled }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.error("login item: \(error)")
        }
        refreshTick += 1
    }

    // MARK: Пароль

    enum PasswordResult: Equatable { case saved, mismatch, wrongPassword, error(String) }

    /// Пароль проверяется через OpenDirectory до сохранения — иначе агент будет вводить неверный пароль.
    func storePassword(_ pw: String, confirm: String) -> PasswordResult {
        guard pw == confirm else { return .mismatch }
        guard !pw.isEmpty, KeystrokePlan.utf16Chunks(fromUTF8: Data(pw.utf8)) != nil else { return .error(L("пустой пароль или управляющие символы", "empty password or control characters")) }
        do {
            let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
            let record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
            try record.verifyPassword(pw)
        } catch {
            return .wrongPassword
        }
        do {
            var data = Data(pw.utf8)
            defer { data.resetBytes(in: 0..<data.count) }
            try SecretStore.save(data, for: .loginPassword)
            // Сразу читаем обратно: если macOS спросит доступ — пусть спросит сейчас, а не на экране блокировки.
            _ = try SecretStore.load(.loginPassword)
        } catch {
            return .error("\(error)")
        }
        Log.event("password-saved")
        refreshTick += 1
        return .saved
    }

    func clearPassword() {
        SecretStore.delete(.loginPassword)
        Log.event("password-cleared")
        refreshTick += 1
    }

    // MARK: Лица

    func deleteFace(_ id: UUID) {
        var db = (try? TemplateRepository.load()) ?? TemplateDatabase()
        db.faces.removeAll { $0.id == id }
        try? TemplateRepository.save(db)
        agent.reloadTemplates()
        Log.event("face-deleted")
    }

    func addFace(name: String, embeddings: [[Float]], modelIdentifier: String) throws {
        var db = (try? TemplateRepository.load()) ?? TemplateDatabase()
        db.faces.append(FaceTemplate(name: name, modelIdentifier: modelIdentifier, embeddings: embeddings))
        try TemplateRepository.save(db)
        agent.reloadTemplates()
        Log.event("face-enrolled", ["samples": embeddings.count])
    }

    func openModelsFolder() {
        try? FaceUnlockPaths.ensureSupportDirectory()
        NSWorkspace.shared.open(FaceUnlockPaths.modelsDirectory)
    }

    func reloadModel() {
        agent.reloadTemplates()
    }
}

/// Захват кадров для окон регистрации и теста (агент в это время не сканирует — экран разблокирован).
final class PreviewCamera {
    let feed = CameraFeed()
    let queue = DispatchQueue(label: "com.lielon.FaceUnlock.preview")

    func start(allowExternal: Bool, onFrame: @escaping (CVPixelBuffer, CFTimeInterval) -> Void, onError: @escaping (String) -> Void) {
        feed.maxFPS = 10
        feed.onFrame = onFrame
        feed.start(allowExternal: allowExternal) { err in
            if let err { DispatchQueue.main.async { onError("\(err)") } }
        }
    }

    func stop() { feed.stop() }
}

// MARK: - Регистрация лица

@MainActor
final class EnrollmentModel: ObservableObject {
    enum Bucket: String, CaseIterable { case center, left, right, up, down
        var title: String {
            switch self {
            case .center: return L("прямо", "straight")
            case .left: return L("влево", "left")
            case .right: return L("вправо", "right")
            case .up: return L("вверх", "up")
            case .down: return L("вниз", "down")
            }
        }
    }

    static let perBucket = 5
    @Published var counts: [Bucket: Int] = [:]
    @Published var hint = L("Смотрите в камеру", "Look at the camera")
    @Published var error: String?
    @Published var finished = false
    @Published var running = false

    let camera = PreviewCamera()
    private var pipeline: RecognitionPipeline?
    private var embeddings: [[Float]] = []
    private var lastAccepted: CFTimeInterval = 0
    private weak var app: AppModel?
    private var name = ""

    var total: Int { counts.values.reduce(0, +) }
    var progress: Double {
        Double(Bucket.allCases.map { min(counts[$0] ?? 0, Self.perBucket) }.reduce(0, +)) / Double(Bucket.allCases.count * Self.perBucket)
    }
    var canFinish: Bool { total >= 10 && (counts[.center] ?? 0) >= 3 }

    func start(app: AppModel, name: String) {
        self.app = app
        self.name = name
        guard app.cameraAuthorized else { error = L("Нет доступа к камере", "No camera access"); return }
        do { pipeline = try app.agent.makePipeline() } catch { self.error = "\(error)"; return }
        counts = [:]; embeddings = []; finished = false; error = nil; running = true
        let pipeline = pipeline!
        camera.start(allowExternal: app.settings.allowExternalCameras, onFrame: { [weak self] pb, t in
            let report = pipeline.process(pb, computeScores: false)
            Task { @MainActor in self?.consume(report, at: t) }
        }, onError: { [weak self] in self?.error = $0 })
    }

    func stop() {
        camera.stop()
        running = false
    }

    private func bucket(for s: FaceSample) -> Bucket? {
        let y = s.yawDegrees, p = s.pitchDegrees
        if abs(y) < 7 && abs(p) < 7 { return .center }
        if abs(y) >= abs(p) {
            if y <= -10 { return .left }
            if y >= 10 { return .right }
        } else {
            if p <= -8 { return .up }
            if p >= 8 { return .down }
        }
        return nil
    }

    private func consume(_ r: FrameReport, at t: CFTimeInterval) {
        guard running else { return }
        switch r.status {
        case .noFace: hint = L("Лицо не найдено", "No face found"); return
        case .rejected(let why):
            hint = why == "too-small" ? L("Подвиньтесь ближе", "Move closer") : why == "pose" ? L("Слишком сильный поворот", "Head turned too far") : L("Держите лицо в кадре", "Keep your face in the frame")
            return
        case .analyzed: break
        }
        guard r.faceCount == 1 else { hint = L("В кадре должен быть один человек", "Only one person should be in the frame"); return }
        guard let s = r.sample, let e = r.embedding else { return }
        guard let b = bucket(for: s) else { hint = nextHint(); return }
        guard (counts[b] ?? 0) < Self.perBucket, t - lastAccepted > 0.15 else { hint = nextHint(); return }
        // Отбрасываем кадр, если он «чужой» относительно уже собранных (кто-то прошёл мимо).
        if embeddings.count >= 3 {
            let center = VectorMath.l2Normalized(VectorMath.mean(embeddings))
            if VectorMath.cosine(center, e) < 0.4 { hint = L("Кадр не похож на предыдущие — держите лицо в кадре", "This frame doesn't match the previous ones — keep your face in the frame"); return }
        }
        lastAccepted = t
        embeddings.append(e)
        counts[b, default: 0] += 1
        hint = nextHint()
        if progress >= 0.999 { finish() }
    }

    private func nextHint() -> String {
        for b in Bucket.allCases where (counts[b] ?? 0) < Self.perBucket {
            return L("Медленно поверните голову \(b.title)", "Slowly turn your head \(b.title)")
        }
        return L("Готово", "Done")
    }

    func finish() {
        guard let app, let pipeline else { return }
        stop()
        let curated = EnrollmentCurator.curate(embeddings)
        guard curated.count >= 8 else { error = L("Слишком мало качественных кадров, попробуйте ещё раз", "Too few good frames, please try again"); return }
        do {
            try app.addFace(name: name, embeddings: curated, modelIdentifier: pipeline.embedder.identifier)
            finished = true
        } catch {
            self.error = L("Не удалось сохранить: \(error)", "Couldn't save: \(error)")
        }
    }
}

// MARK: - Тест распознавания

@MainActor
final class RecognitionTestModel: ObservableObject {
    @Published var lines: [String] = []
    @Published var status = ""
    @Published var running = false
    @Published var error: String?

    let camera = PreviewCamera()
    private var pipeline: RecognitionPipeline?
    private var engine: AuthEngine?
    private var names: [UUID: String] = [:]

    func start(app: AppModel) {
        guard app.cameraAuthorized else { error = L("Нет доступа к камере", "No camera access"); return }
        do { pipeline = try app.agent.makePipeline() } catch { self.error = "\(error)"; return }
        engine = AuthEngine(config: .init(settings: app.settings))
        names = Dictionary(uniqueKeysWithValues: app.agent.templateList.map { ($0.id, $0.name) })
        lines = []; error = nil; running = true
        let pipeline = pipeline!
        camera.start(allowExternal: app.settings.allowExternalCameras, onFrame: { [weak self] pb, t in
            let r = pipeline.process(pb)
            Task { @MainActor in self?.consume(r, at: t) }
        }, onError: { [weak self] in self?.error = $0 })
    }

    func stop() { camera.stop(); running = false }

    private func consume(_ r: FrameReport, at t: CFTimeInterval) {
        guard running, var engine else { return }
        var parts: [String] = []
        switch r.status {
        case .noFace: parts.append(L("лица нет", "no face"))
        case .rejected(let why): parts.append(L("кадр отклонён: \(why)", "frame rejected: \(why)"))
        case .analyzed:
            let scores = r.scores.sorted { $0.value > $1.value }.map { "\(names[$0.key] ?? "?")=\(String(format: "%.3f", $0.value))" }
            parts.append(scores.isEmpty ? L("нет шаблонов", "no templates") : scores.joined(separator: " "))
            if let s = r.sample { parts.append(String(format: "yaw %.0f° pitch %.0f°", s.yawDegrees, s.pitchDegrees)) }
            if let o = r.eyeOpenness { parts.append(String(format: L("глаза %.2f", "eyes %.2f"), o)) }
            parts.append(L("моргания \(r.blinkCount)", "blinks \(r.blinkCount)"))
            parts.append(r.liveness.motionObserved ? L("движение ✓", "motion ✓") : L("движение …", "motion …"))
            if r.liveness.frozenReplaySuspected { parts.append(L("СТОП-КАДР", "FROZEN FRAME")) }
            if let p = r.padLiveScore { parts.append(String(format: "PAD %.2f", p)) }
            let d = engine.process(FrameEvidence(scores: r.scores, padLiveScore: r.padLiveScore, liveness: r.liveness, timestamp: t))
            switch d {
            case .pending(let why): status = L("ожидание: \(why)", "waiting: \(why)")
            case .unlock(let id, let score): status = L("✅ РАЗБЛОКИРОВАЛ БЫ: \(names[id] ?? "?") (\(String(format: "%.3f", score)))", "✅ WOULD UNLOCK: \(names[id] ?? "?") (\(String(format: "%.3f", score)))")
            case .noMatch(let best): status = L("❌ не совпало (лучшее \(String(format: "%.3f", best)))", "❌ no match (best \(String(format: "%.3f", best)))")
            case .spoofSuspected(let why): status = L("⚠️ подозрение на подделку: \(why)", "⚠️ spoof suspected: \(why)")
            }
            self.engine = engine
        }
        parts.append(String(format: L("%.0f мс", "%.0f ms"), r.elapsedMs))
        lines.insert(parts.joined(separator: " · "), at: 0)
        if lines.count > 14 { lines.removeLast(lines.count - 14) }
    }
}
