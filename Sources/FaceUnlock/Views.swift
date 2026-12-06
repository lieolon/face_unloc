import AVFoundation
import AppKit
import FaceUnlockCore
import SwiftUI

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = true
        v.layer = layer
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct MainView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        TabView {
            ReadinessView(app: app).tabItem { Text(L("Готовность", "Readiness")) }
            FacesView(app: app).tabItem { Text(L("Лица", "Faces")) }
            TestView(app: app).tabItem { Text(L("Тест", "Test")) }
            SettingsView(app: app).tabItem { Text(L("Настройки", "Settings")) }
        }
        .padding()
        .frame(minWidth: 620, minHeight: 520)
        // Разрешения меняются в Системных настройках, а не в этом окне — перепроверяем раз в секунду
        // и при возврате в приложение.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in app.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in app.refreshPermissions() }
    }
}

private struct CheckRow: View {
    let ok: Bool
    let title: String
    var detail: String = ""
    var action: (String, () -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let action, !ok { Button(action.0, action: action.1) }
        }
    }
}

struct ReadinessView: View {
    @ObservedObject var app: AppModel
    @State private var password = ""
    @State private var confirm = ""
    @State private var passwordMessage = ""

    var body: some View {
        let _ = app.refreshTick
        let cameraFound = CameraFeed.selectDevice(allowExternal: app.settings.allowExternalCameras) != nil
        let checks = [app.agent.isModelLoaded, app.cameraAuthorized, cameraFound, app.accessibilityTrusted, app.agent.hasPassword, app.agent.hasTemplates]
        let done = checks.filter { $0 }.count
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("FaceUnlock").font(.title2.bold())
                            Text(Branding.version).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(done == checks.count
                             ? L("Всё готово. Заблокируйте Mac (⌃⌘Q), отойдите и вернитесь — или просто нажмите любую клавишу.", "All set. Lock your Mac (⌃⌘Q), step away and come back — or just press any key.")
                             : L("Осталось шагов: \(checks.count - done) из \(checks.count)", "Steps left: \(checks.count - done) of \(checks.count)"))
                            .foregroundStyle(done == checks.count ? .green : .secondary)
                        ProgressView(value: Double(done), total: Double(checks.count))
                            .tint(done == checks.count ? .green : .accentColor)
                    }
                }
                .padding(.vertical, 4)
            }
            Section(L("Что нужно для работы", "What's needed")) {
                CheckRow(ok: app.agent.isModelLoaded, title: L("Модель распознавания", "Recognition model"), detail: app.agent.modelStatus,
                         action: (L("Открыть папку", "Open folder"), app.openModelsFolder))
                if !app.agent.isModelLoaded {
                    Button(L("Перезагрузить модель", "Reload model")) { app.reloadModel() }
                }
                CheckRow(ok: app.cameraAuthorized, title: L("Доступ к камере", "Camera access"), action: (L("Разрешить", "Allow"), app.requestCamera))
                let cam = CameraFeed.selectDevice(allowExternal: app.settings.allowExternalCameras)
                let others = CameraFeed.availableDeviceNames()
                CheckRow(ok: cam != nil, title: L("Камера: ", "Camera: ") + (cam?.localizedName ?? L("не найдена", "not found")),
                         detail: cam != nil ? "" : (others.isEmpty
                            ? L("Подключите USB-камеру или iPhone (Continuity Camera), затем включите «Разрешить внешние камеры» в настройках", "Connect a USB camera or an iPhone (Continuity Camera), then turn on “Allow external cameras” in Settings")
                            : L("Найдены: \(others.joined(separator: ", ")) — включите «Разрешить внешние камеры» в настройках", "Found: \(others.joined(separator: ", ")) — turn on “Allow external cameras” in Settings")))
                CheckRow(ok: app.accessibilityTrusted, title: L("Универсальный доступ (ввод пароля)", "Accessibility (to type the password)"),
                         detail: L("Системные настройки → Конфиденциальность → Универсальный доступ", "System Settings → Privacy & Security → Accessibility"),
                         action: (L("Разрешить", "Allow"), app.requestAccessibility))
                if !app.accessibilityTrusted {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L("Переключатель уже включён, а здесь всё ещё оранжевое? macOS часто применяет это разрешение только после перезапуска. Если не поможет — удалите FaceUnlock из списка кнопкой «−» и добавьте снова.", "The switch is already on but this is still orange? macOS often applies this permission only after a restart. If that doesn't help, remove FaceUnlock from the list with “−” and add it again."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L("Перезапустить FaceUnlock", "Restart FaceUnlock")) { app.relaunch() }
                    }
                }
                CheckRow(ok: app.agent.hasPassword, title: L("Пароль входа сохранён в Keychain", "Login password saved in Keychain"))
                CheckRow(ok: app.agent.hasTemplates, title: L("Лицо зарегистрировано", "Face enrolled"), detail: L("\(app.agent.templateList.count) шт.", "Faces: \(app.agent.templateList.count)"))
                Toggle(L("Запускать при входе в систему", "Launch at login"), isOn: Binding(get: { app.loginItemEnabled }, set: { app.setLoginItem($0) }))
            }
            Section(L("Пароль входа в macOS", "macOS login password")) {
                SecureField(L("Пароль", "Password"), text: $password)
                SecureField(L("Повторите пароль", "Repeat password"), text: $confirm)
                HStack {
                    Button(app.agent.hasPassword ? L("Обновить пароль", "Update password") : L("Сохранить пароль", "Save password")) {
                        switch app.storePassword(password, confirm: confirm) {
                        case .saved: passwordMessage = L("Сохранено", "Saved"); password = ""; confirm = ""
                        case .mismatch: passwordMessage = L("Пароли не совпадают", "Passwords don't match")
                        case .wrongPassword: passwordMessage = L("Это не пароль пользователя \(NSUserName())", "This is not the password of user \(NSUserName())")
                        case .error(let e): passwordMessage = e
                        }
                    }
                    .disabled(password.isEmpty)
                    if app.agent.hasPassword {
                        Button(L("Удалить пароль", "Delete password"), role: .destructive) { app.clearPassword() }
                    }
                    Text(passwordMessage).foregroundStyle(.secondary)
                }
                Text(L("Пароль проверяется через систему перед сохранением и хранится только в локальном Keychain (без синхронизации iCloud).", "The password is verified by the system before saving and is kept only in the local Keychain (no iCloud sync)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if app.agent.state.lockedOut {
                Section(L("Блокировка", "Lockout")) {
                    HStack {
                        Text(L("Слишком много неудачных попыток. Войдите паролем или сбросьте.", "Too many failed attempts. Log in with your password or reset."))
                        Button(L("Сбросить", "Reset")) { app.agent.resetLockout() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct FacesView: View {
    @ObservedObject var app: AppModel
    @StateObject private var enroll = EnrollmentModel()
    @State private var name = L("Основное лицо", "Main face")

    var body: some View {
        let _ = app.refreshTick
        VStack(alignment: .leading, spacing: 12) {
            if enroll.running {
                CameraPreview(session: enroll.camera.feed.session)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                ProgressView(value: enroll.progress)
                HStack {
                    ForEach(EnrollmentModel.Bucket.allCases, id: \.self) { b in
                        Text("\(b.title) \(min(enroll.counts[b] ?? 0, EnrollmentModel.perBucket))/\(EnrollmentModel.perBucket)")
                            .font(.caption).foregroundStyle((enroll.counts[b] ?? 0) >= EnrollmentModel.perBucket ? .green : .secondary)
                    }
                }
                Text(enroll.hint).font(.headline)
                HStack {
                    Button(L("Отмена", "Cancel")) { enroll.stop() }
                    Button(L("Готово", "Done")) { enroll.finish() }.disabled(!enroll.canFinish)
                }
            } else {
                List {
                    ForEach(app.agent.templateList) { t in
                        HStack {
                            Text(t.name)
                            Spacer()
                            Text(L("\(t.embeddings.count) снимков · \(t.createdAt.formatted(date: .abbreviated, time: .shortened))", "\(t.embeddings.count) samples · \(t.createdAt.formatted(date: .abbreviated, time: .shortened))"))
                                .font(.caption).foregroundStyle(.secondary)
                            Button(role: .destructive) { app.deleteFace(t.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                .frame(minHeight: 140)
                HStack {
                    TextField(L("Название", "Name"), text: $name).frame(width: 220)
                    Button(L("Добавить лицо", "Add face")) { enroll.start(app: app, name: name) }
                        .disabled(!app.agent.isModelLoaded || name.isEmpty)
                }
                if enroll.finished { Text(L("Лицо добавлено ✓", "Face added ✓")).foregroundStyle(.green) }
                Text(L("Добавьте второе лицо (например, в очках) для надёжности. Снимки лица не сохраняются — только зашифрованные векторы признаков.", "Add a second look (for example, with glasses) for reliability. Face images are never saved — only encrypted feature vectors."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let e = enroll.error { Text(e).foregroundStyle(.red) }
            Spacer()
        }
        .onDisappear { enroll.stop() }
    }
}

struct TestView: View {
    @ObservedObject var app: AppModel
    @StateObject private var test = RecognitionTestModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(test.running ? L("Остановить", "Stop") : L("Запустить тест", "Start test")) {
                    test.running ? test.stop() : test.start(app: app)
                }
                .disabled(!app.agent.isModelLoaded)
                Text(test.status).font(.headline)
            }
            if test.running {
                CameraPreview(session: test.camera.feed.session)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(test.lines.enumerated()), id: \.offset) { Text($0.element).font(.system(.caption, design: .monospaced)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let e = test.error { Text(e).foregroundStyle(.red) }
            Text(L("Здесь видно сходство с каждым лицом и сигналы живости — по ним подбирайте порог в «Настройках». Пароль в этом режиме не вводится.", "Here you can see the similarity to each face and the liveness signals — use them to tune the threshold in Settings. The password is never typed in this mode."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { test.stop() }
    }
}

struct SettingsView: View {
    @ObservedObject var app: AppModel

    private func binding<T>(_ kp: WritableKeyPath<FaceUnlockSettings, T>) -> Binding<T> {
        Binding(get: { app.settings[keyPath: kp] }, set: { v in
            var s = app.settings
            s[keyPath: kp] = v
            app.save(s)
        })
    }

    var body: some View {
        let _ = app.refreshTick
        Form {
            Section {
                Toggle(L("Разблокировать Mac лицом", "Unlock Mac with face"), isOn: binding(\.enabled))
                Picker(L("Язык", "Language"), selection: Binding(
                    get: { UILanguage.override?.rawValue ?? "" },
                    set: { UILanguage.override = UILanguage(rawValue: $0); app.refreshTick += 1 })) {
                    Text(L("Как в системе", "System")).tag("")
                    Text("English").tag("en")
                    Text("Русский").tag("ru")
                }
                Toggle(L("Задержка после ручной блокировки (уйти и вернуться или нажать клавишу)", "Delay after manual lock (step away and back, or press a key)"), isOn: binding(\.delayUnlockAfterManualLock))
            }
            Section(L("Распознавание", "Recognition")) {
                LabeledContent(L("Порог сходства: \(String(format: "%.2f", app.settings.matchThreshold))", "Similarity threshold: \(String(format: "%.2f", app.settings.matchThreshold))")) {
                    Slider(value: Binding(get: { Double(app.settings.matchThreshold) }, set: { var s = app.settings; s.matchThreshold = Float($0); app.save(s) }), in: 0.30...0.90, step: 0.01)
                }
                Stepper(L("Совпавших кадров нужно: \(app.settings.quorumFrames) из \(app.settings.windowFrames)", "Matching frames required: \(app.settings.quorumFrames) of \(app.settings.windowFrames)"), value: binding(\.quorumFrames), in: 2...app.settings.windowFrames)
                Stepper(L("Окно кадров: \(app.settings.windowFrames)", "Frame window: \(app.settings.windowFrames)"), value: binding(\.windowFrames), in: 3...15)
                Stepper(L("Неудачных попыток до блокировки: \(app.settings.maxFailedAttempts)", "Failed attempts before lockout: \(app.settings.maxFailedAttempts)"), value: binding(\.maxFailedAttempts), in: 1...10)
            }
            Section(L("Проверка живости", "Liveness check")) {
                Toggle(L("Требовать микродвижения лица", "Require subtle face movement"), isOn: binding(\.requireMotion))
                Toggle(L("Требовать моргание", "Require blinking"), isOn: binding(\.requireBlink))
                LabeledContent(L("Порог PAD-модели: \(String(format: "%.2f", app.settings.antiSpoofThreshold))", "PAD model threshold: \(String(format: "%.2f", app.settings.antiSpoofThreshold))")) {
                    Slider(value: Binding(get: { Double(app.settings.antiSpoofThreshold) }, set: { var s = app.settings; s.antiSpoofThreshold = Float($0); app.save(s) }), in: 0...1, step: 0.01)
                }
            }
            Section(L("Безопасность", "Security")) {
                Picker(L("Требовать пароль после", "Require password after"), selection: binding(\.reauthIntervalSeconds)) {
                    Text(L("Выкл", "Off")).tag(0.0)
                    Text(L("1 час", "1 hour")).tag(3600.0)
                    Text(L("4 часа", "4 hours")).tag(14400.0)
                    Text(L("8 часов", "8 hours")).tag(28800.0)
                    Text(L("24 часа", "24 hours")).tag(86400.0)
                }
                Picker(L("Выключать камеру без лица через", "Turn camera off with no face after"), selection: binding(\.idleCameraTimeoutSeconds)) {
                    Text(L("1 мин", "1 min")).tag(60.0)
                    Text(L("2 мин", "2 min")).tag(120.0)
                    Text(L("5 мин", "5 min")).tag(300.0)
                }
                Toggle(L("Разрешить внешние камеры (менее безопасно)", "Allow external cameras (less secure)"), isOn: binding(\.allowExternalCameras))
            }
        }
        .formStyle(.grouped)
    }
}
