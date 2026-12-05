import AppKit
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
        statusItem.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "FaceUnlock")
        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        enableItem.target = self
        menu.addItem(enableItem)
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
        enableItem.state = agent.settings.enabled ? .on : .off
    }

    @objc func toggleEnabled() {
        var s = agent.settings
        s.enabled.toggle()
        model.save(s)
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
