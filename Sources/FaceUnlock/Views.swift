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
            ReadinessView(app: app).tabItem { Text("Готовность") }
            FacesView(app: app).tabItem { Text("Лица") }
            TestView(app: app).tabItem { Text("Тест") }
            SettingsView(app: app).tabItem { Text("Настройки") }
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
                             ? "Всё готово. Заблокируйте Mac (⌃⌘Q), отойдите и вернитесь — или просто нажмите любую клавишу."
                             : "Осталось шагов: \(checks.count - done) из \(checks.count)")
                            .foregroundStyle(done == checks.count ? .green : .secondary)
                        ProgressView(value: Double(done), total: Double(checks.count))
                            .tint(done == checks.count ? .green : .accentColor)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Что нужно для работы") {
                CheckRow(ok: app.agent.isModelLoaded, title: "Модель распознавания", detail: app.agent.modelStatus,
                         action: ("Открыть папку", app.openModelsFolder))
                if !app.agent.isModelLoaded {
                    Button("Перезагрузить модель") { app.reloadModel() }
                }
                CheckRow(ok: app.cameraAuthorized, title: "Доступ к камере", action: ("Разрешить", app.requestCamera))
                let cam = CameraFeed.selectDevice(allowExternal: app.settings.allowExternalCameras)
                let others = CameraFeed.availableDeviceNames()
                CheckRow(ok: cam != nil, title: "Камера: \(cam?.localizedName ?? "не найдена")",
                         detail: cam != nil ? "" : (others.isEmpty
                            ? "Подключите USB-камеру или iPhone (Continuity Camera), затем включите «Разрешить внешние камеры» в настройках"
                            : "Найдены: \(others.joined(separator: ", ")) — включите «Разрешить внешние камеры» в настройках"))
                CheckRow(ok: app.accessibilityTrusted, title: "Универсальный доступ (ввод пароля)",
                         detail: "Системные настройки → Конфиденциальность → Универсальный доступ",
                         action: ("Разрешить", app.requestAccessibility))
                if !app.accessibilityTrusted {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Переключатель уже включён, а здесь всё ещё оранжевое? macOS часто применяет это разрешение только после перезапуска. Если не поможет — удалите FaceUnlock из списка кнопкой «−» и добавьте снова.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Перезапустить FaceUnlock") { app.relaunch() }
                    }
                }
                CheckRow(ok: app.agent.hasPassword, title: "Пароль входа сохранён в Keychain")
                CheckRow(ok: app.agent.hasTemplates, title: "Лицо зарегистрировано", detail: "\(app.agent.templateList.count) шт.")
                Toggle("Запускать при входе в систему", isOn: Binding(get: { app.loginItemEnabled }, set: { app.setLoginItem($0) }))
            }
            Section("Пароль входа в macOS") {
                SecureField("Пароль", text: $password)
                SecureField("Повторите пароль", text: $confirm)
                HStack {
                    Button(app.agent.hasPassword ? "Обновить пароль" : "Сохранить пароль") {
                        switch app.storePassword(password, confirm: confirm) {
                        case .saved: passwordMessage = "Сохранено"; password = ""; confirm = ""
                        case .mismatch: passwordMessage = "Пароли не совпадают"
                        case .wrongPassword: passwordMessage = "Это не пароль пользователя \(NSUserName())"
                        case .error(let e): passwordMessage = e
                        }
                    }
                    .disabled(password.isEmpty)
                    if app.agent.hasPassword {
                        Button("Удалить пароль", role: .destructive) { app.clearPassword() }
                    }
                    Text(passwordMessage).foregroundStyle(.secondary)
                }
                Text("Пароль проверяется через систему перед сохранением и хранится только в локальном Keychain (без синхронизации iCloud).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if app.agent.state.lockedOut {
                Section("Блокировка") {
                    HStack {
                        Text("Слишком много неудачных попыток. Войдите паролем или сбросьте.")
                        Button("Сбросить") { app.agent.resetLockout() }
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
    @State private var name = "Основное лицо"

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
                    Button("Отмена") { enroll.stop() }
                    Button("Готово") { enroll.finish() }.disabled(!enroll.canFinish)
                }
            } else {
                List {
                    ForEach(app.agent.templateList) { t in
                        HStack {
                            Text(t.name)
                            Spacer()
                            Text("\(t.embeddings.count) снимков · \(t.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            Button(role: .destructive) { app.deleteFace(t.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                .frame(minHeight: 140)
                HStack {
                    TextField("Название", text: $name).frame(width: 220)
                    Button("Добавить лицо") { enroll.start(app: app, name: name) }
                        .disabled(!app.agent.isModelLoaded || name.isEmpty)
                }
                if enroll.finished { Text("Лицо добавлено ✓").foregroundStyle(.green) }
                Text("Добавьте второе лицо (например, в очках) для надёжности. Снимки лица не сохраняются — только зашифрованные векторы признаков.")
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
                Button(test.running ? "Остановить" : "Запустить тест") {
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
            Text("Здесь видно сходство с каждым лицом и сигналы живости — по ним подбирайте порог в «Настройках». Пароль в этом режиме не вводится.")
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
        Form {
            Section {
                Toggle("Разблокировать Mac лицом", isOn: binding(\.enabled))
                Toggle("Задержка после ручной блокировки (уйти и вернуться или нажать клавишу)", isOn: binding(\.delayUnlockAfterManualLock))
            }
            Section("Распознавание") {
                LabeledContent("Порог сходства: \(String(format: "%.2f", app.settings.matchThreshold))") {
                    Slider(value: Binding(get: { Double(app.settings.matchThreshold) }, set: { var s = app.settings; s.matchThreshold = Float($0); app.save(s) }), in: 0.30...0.90, step: 0.01)
                }
                Stepper("Совпавших кадров нужно: \(app.settings.quorumFrames) из \(app.settings.windowFrames)", value: binding(\.quorumFrames), in: 2...app.settings.windowFrames)
                Stepper("Окно кадров: \(app.settings.windowFrames)", value: binding(\.windowFrames), in: 3...15)
                Stepper("Неудачных попыток до блокировки: \(app.settings.maxFailedAttempts)", value: binding(\.maxFailedAttempts), in: 1...10)
            }
            Section("Проверка живости") {
                Toggle("Требовать микродвижения лица", isOn: binding(\.requireMotion))
                Toggle("Требовать моргание", isOn: binding(\.requireBlink))
                LabeledContent("Порог PAD-модели: \(String(format: "%.2f", app.settings.antiSpoofThreshold))") {
                    Slider(value: Binding(get: { Double(app.settings.antiSpoofThreshold) }, set: { var s = app.settings; s.antiSpoofThreshold = Float($0); app.save(s) }), in: 0...1, step: 0.01)
                }
            }
            Section("Безопасность") {
                Picker("Требовать пароль после", selection: binding(\.reauthIntervalSeconds)) {
                    Text("Выкл").tag(0.0)
                    Text("1 час").tag(3600.0)
                    Text("4 часа").tag(14400.0)
                    Text("8 часов").tag(28800.0)
                    Text("24 часа").tag(86400.0)
                }
                Picker("Выключать камеру без лица через", selection: binding(\.idleCameraTimeoutSeconds)) {
                    Text("1 мин").tag(60.0)
                    Text("2 мин").tag(120.0)
                    Text("5 мин").tag(300.0)
                }
                Toggle("Разрешить внешние камеры (менее безопасно)", isOn: binding(\.allowExternalCameras))
            }
        }
        .formStyle(.grouped)
    }
}
