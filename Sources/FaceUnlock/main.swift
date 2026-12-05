import AVFoundation
import AppKit
import ImageIO
import QuartzCore
import FaceUnlockCore
import Foundation
import SwiftUI

// MARK: - CLI

let args = CommandLine.arguments.dropFirst()

func printJSON(_ obj: Any) {
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
       let s = String(data: d, encoding: .utf8) { print(s) }
}

if args.contains("--help") || args.contains("-h") {
    print("""
    FaceUnlock — разблокировка Mac лицом.
      (без аргументов)   запустить агент в строке меню
      --status           статус в JSON (без секретов)
      --reset-lockout    сбросить блокировку после неудачных попыток
      --forget-password  удалить сохранённый пароль из Keychain
      --forget-faces     удалить все шаблоны лиц и ключ шифрования
    """)
    exit(0)
}
if args.contains("--status") {
    let agent = UnlockAgent()
    agent.reloadTemplates()
    printJSON(agent.statusDictionary())
    exit(0)
}
if args.contains("--reset-lockout") {
    var st = JSONFileStore.load(AgentState.self, from: FaceUnlockPaths.stateFile) ?? AgentState()
    st.lockedOut = false; st.failedAttempts = 0
    try? JSONFileStore.save(st, to: FaceUnlockPaths.stateFile)
    print("ok")
    exit(0)
}
if args.contains("--forget-password") {
    SecretStore.delete(.loginPassword)
    print("ok")
    exit(0)
}
// Диагностика: эмбеддинги готовых кропов 112×112 (--embed a.png b.png) или фото с поиском и
// выравниванием лица (--compare a.jpg b.jpg …) — печатает попарное сходство.
if let flag = ["--embed", "--compare"].first(where: args.contains) {
    let paths = args.filter { !$0.hasPrefix("--") }
    do {
        let embedder = try FaceEmbedder()
        let analyzer = FaceAnalyzer()
        var vecs: [(String, [Float])] = []
        for p in paths {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil),
                  // Миниатюра с учётом EXIF-ориентации (фото с телефона часто «лежат на боку»).
                  let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1600,
                  ] as CFDictionary) else { print("\(p): не читается"); continue }
            let face: AlignedFace
            if flag == "--embed" {
                let n = 112
                var buf = [UInt8](repeating: 0, count: n * n * 4)
                let made: CGImage? = buf.withUnsafeMutableBytes { raw in
                    let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    ctx?.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
                    return ctx?.makeImage()
                }
                face = AlignedFace(width: n, height: n, rgba: buf, image: made!)
            } else {
                var pb: CVPixelBuffer?
                CVPixelBufferCreate(nil, img.width, img.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferCGImageCompatibilityKey: true] as CFDictionary, &pb)
                guard let pb else { continue }
                CVPixelBufferLockBaseAddress(pb, [])
                let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: img.width, height: img.height, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                ctx?.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                CVPixelBufferUnlockBaseAddress(pb, [])
                switch analyzer.analyze(pb, maxPoseDegrees: 45, minFaceWidth: 40) {
                case .face(let s):
                    face = s.aligned
                    print("\(p): лицо, yaw \(Int(s.yawDegrees))° residual \(String(format: "%.1f", s.alignmentResidual))")
                    if let dir = ProcessInfo.processInfo.environment["FACEUNLOCK_DUMP_DIR"],
                       let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir).appendingPathComponent(URL(fileURLWithPath: p).lastPathComponent + ".aligned.png") as CFURL, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(dest, s.aligned.image, nil); CGImageDestinationFinalize(dest)
                    }
                case .rejected(let why, _):
                    print("\(p): кадр отклонён (\(why))"); continue
                case .noFace:
                    print("\(p): лицо не найдено"); continue
                }
            }
            let e = try embedder.embed(face)
            vecs.append((p, e))
            if flag == "--embed" { print("\(p): " + e.prefix(6).map { String(format: "%.4f", $0) }.joined(separator: " ")) }
        }
        for i in 0..<vecs.count { for j in (i + 1)..<vecs.count {
            print(String(format: "%.3f  %@ ↔ %@", VectorMath.cosine(vecs[i].1, vecs[j].1), (vecs[i].0 as NSString).lastPathComponent, (vecs[j].0 as NSString).lastPathComponent))
        } }
    } catch {
        print("ошибка: \(error)")
        exit(1)
    }
    exit(0)
}
// Диагностика с камерой: ~12 с регистрации во временный шаблон, затем ~12 с распознавания.
// Отчёт и несколько выровненных кропов пишутся в каталог <out>. Ничего не сохраняет в настройки.
//   open -n /Applications/FaceUnlock.app --args --camera-check /tmp/out
if let i = args.firstIndex(of: "--camera-check") {
    let outDir = URL(fileURLWithPath: args.index(after: i) < args.endIndex ? args[args.index(after: i)] : NSTemporaryDirectory())
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    var lines: [String] = []
    func say(_ s: String) {
        lines.append(s)
        try? lines.joined(separator: "\n").write(to: outDir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }
    let settings = JSONFileStore.load(FaceUnlockSettings.self, from: FaceUnlockPaths.settingsFile) ?? FaceUnlockSettings()
    let sem = DispatchSemaphore(value: 0)
    AVCaptureDevice.requestAccess(for: .video) { _ in sem.signal() }
    sem.wait()
    guard CameraFeed.authorization == .authorized else { say("камера: нет доступа"); exit(2) }
    guard let pipeline = try? RecognitionPipeline(settings: settings, templates: []) else { say("модель не загрузилась"); exit(3) }
    say("модель: \(pipeline.embedder.identifier)")
    say("камера: \(CameraFeed.selectDevice(allowExternal: settings.allowExternalCameras)?.localizedName ?? "нет")")

    let feed = CameraFeed()
    feed.maxFPS = 10
    let lock = NSLock()
    var phase = 0 // 0 — регистрация, 1 — проверка
    var enrollEmb: [[Float]] = []
    var template: FaceTemplate?
    var engine = AuthEngine(config: .init(settings: settings))
    var stats: [String: Int] = [:]
    var scores: [Float] = []
    var decisions: [String] = []
    var dumped = 0
    var start = CACurrentMediaTime()

    feed.onFrame = { pb, t in
        lock.lock(); defer { lock.unlock() }
        if phase == 1, let template {
            pipeline.update(settings: settings, templates: [template])
        }
        let r = pipeline.process(pb, computeScores: phase == 1)
        switch r.status {
        case .noFace: stats["p\(phase)-noFace", default: 0] += 1
        case .rejected(let why): stats["p\(phase)-rej-\(why)", default: 0] += 1
        case .analyzed:
            stats["p\(phase)-ok", default: 0] += 1
            if let s = r.sample, dumped < 4, Int(t * 10) % 7 == 0,
               let dest = CGImageDestinationCreateWithURL(outDir.appendingPathComponent("aligned-\(phase)-\(dumped).png") as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, s.aligned.image, nil); CGImageDestinationFinalize(dest)
                dumped += 1
            }
            if phase == 0, let e = r.embedding {
                enrollEmb.append(e)
                if let s = r.sample { stats[String(format: "yaw%+.0f", (s.yawDegrees / 10).rounded() * 10), default: 0] += 1 }
            } else if let tpl = template, let sc = r.scores[tpl.id] {
                scores.append(sc)
                let d = engine.process(FrameEvidence(scores: r.scores, padLiveScore: r.padLiveScore, liveness: r.liveness, timestamp: t))
                if case .pending = d {} else { decisions.append("\(String(format: "%.1f", t - start))s: \(d)") }
                stats["blinks"] = r.blinkCount
                stats["motion"] = r.liveness.motionObserved ? 1 : 0
            }
        }
    }
    feed.start(allowExternal: settings.allowExternalCameras) { err in if let err { say("ошибка камеры: \(err)"); exit(4) } }

    say("Фаза 1: регистрация 12 с — смотрите в камеру, медленно поворачивайте голову")
    Thread.sleep(forTimeInterval: 12)
    lock.lock()
    let curated = EnrollmentCurator.curate(enrollEmb)
    // Разброс внутри регистрации: насколько похожи кадры одного человека между собой.
    var intra: [Float] = []
    for a in 0..<curated.count { for b in (a + 1)..<curated.count { intra.append(VectorMath.cosine(curated[a], curated[b])) } }
    template = FaceTemplate(name: "check", modelIdentifier: pipeline.embedder.identifier, embeddings: curated)
    phase = 1; dumped = 0; start = CACurrentMediaTime()
    pipeline.resetLiveness()
    lock.unlock()
    say("  кадров с лицом: \(enrollEmb.count), в шаблоне: \(curated.count)")
    if !intra.isEmpty {
        let sorted = intra.sorted()
        say(String(format: "  сходство кадров регистрации между собой: min %.3f, медиана %.3f", sorted.first!, sorted[sorted.count / 2]))
    }

    say("Фаза 2: проверка 12 с — смотрите в камеру как обычно")
    Thread.sleep(forTimeInterval: 12)
    feed.stop()
    lock.lock()
    if !scores.isEmpty {
        let s = scores.sorted()
        say(String(format: "  сходство с шаблоном: min %.3f, медиана %.3f, max %.3f (кадров %d, порог %.2f)",
                   s.first!, s[s.count / 2], s.last!, s.count, settings.matchThreshold))
    }
    // Контроль «чужого»: случайные векторы и зеркальные/шумовые кропы дают низкое сходство.
    if let tpl = template {
        var rng = SystemRandomNumberGenerator()
        let rnd = (0..<200).map { _ in tpl.similarity(to: VectorMath.l2Normalized((0..<512).map { _ in Float.random(in: -1...1, using: &rng) })) }
        say(String(format: "  контроль (случайные векторы): max %.3f", rnd.max() ?? 0))
    }
    say("  решения: " + (decisions.isEmpty ? "нет" : decisions.prefix(8).joined(separator: "; ")))
    say("  статистика: " + stats.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
    lock.unlock()
    say("готово")
    exit(0)
}
// Снимок окна настройки и значка строки меню в PNG (для README и проверки вёрстки):
//   FaceUnlock --snapshot /tmp/out   → window.png, menubar.png
if let i = args.firstIndex(of: "--snapshot") {
    let out = URL(fileURLWithPath: args.index(after: i) < args.endIndex ? args[args.index(after: i)] : ".")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    _ = NSApplication.shared
    MainActor.assumeIsolated {
        let agent = UnlockAgent()
        agent.reloadTemplates()
        let model = AppModel(agent: agent)
        let view = NSHostingView(rootView: MainView(app: model))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = view
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("window.png"))
        }
        for (name, disabled) in [("menubar.png", false), ("menubar-off.png", true)] {
            let icon = Branding.menuBarImage(disabled: disabled)
            let size = NSSize(width: 72, height: 72)
            let big = NSImage(size: size, flipped: false) { r in
                NSColor.white.setFill(); r.fill()
                icon.draw(in: r)
                return true
            }
            if let tiff = big.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
            }
        }
    }
    print("ok")
    exit(0)
}
if args.contains("--forget-faces") {
    TemplateRepository.wipe()
    print("ok")
    exit(0)
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let agent = UnlockAgent()
    lazy var model = AppModel(agent: agent)
    var statusItem: NSStatusItem!
    var window: NSWindow?
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let enableItem = NSMenuItem(title: "Разблокировка лицом", action: #selector(toggleEnabled), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FaceUnlockPaths.ensureSupportDirectory()
        agent.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Branding.menuBarImage(disabled: !agent.settings.enabled)
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        enableItem.target = self
        menu.addItem(enableItem)
        let about = NSMenuItem(title: "О программе FaceUnlock", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let open = NSMenuItem(title: "Настройка…", action: #selector(openWindow), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)
        let logs = NSMenuItem(title: "Открыть папку данных", action: #selector(openData), keyEquivalent: "")
        logs.target = self
        menu.addItem(logs)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Выйти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        // Первый запуск или чего-то не хватает — сразу показываем окно настройки.
        if !agent.hasTemplates || !agent.hasPassword || !PasswordInjector.isAccessibilityTrusted || !agent.isModelLoaded {
            openWindow()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        let text: String
        if let block = agent.blockReason {
            switch block {
            case .disabled: text = "Выключено"
            case .lockedOut: text = "Заблокировано после ошибок"
            case .reauthRequired: text = "Нужен вход паролем"
            case .noTemplates: text = agent.isModelLoaded ? "Нет зарегистрированного лица" : "Нет модели распознавания"
            case .noPassword: text = "Пароль не сохранён"
            }
        } else if !PasswordInjector.isAccessibilityTrusted {
            text = "Нет разрешения «Универсальный доступ»"
        } else {
            text = "Готово · разблокировок: \(agent.state.totalFaceUnlocks)"
        }
        statusLine.title = text
        statusItem.button?.image = Branding.menuBarImage(disabled: !agent.settings.enabled)
        enableItem.state = agent.settings.enabled ? .on : .off
    }

    @objc func showAbout() { Branding.showAbout() }

    @objc func toggleEnabled() {
        var s = agent.settings
        s.enabled.toggle()
        model.save(s)
        statusItem.button?.image = Branding.menuBarImage(disabled: !s.enabled)
    }

    @objc func openData() {
        NSWorkspace.shared.open(FaceUnlockPaths.supportDirectory)
    }

    @objc func openWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "FaceUnlock"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: MainView(app: model))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
