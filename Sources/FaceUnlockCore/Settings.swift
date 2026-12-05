import Foundation

/// Пользовательские настройки. Хранятся в `~/Library/Application Support/FaceUnlock/settings.json`.
/// Каждое поле декодируется с дефолтом, поэтому старые файлы настроек остаются совместимыми.
public struct FaceUnlockSettings: Codable, Equatable, Sendable {
    /// Главный выключатель разблокировки лицом.
    public var enabled: Bool = true
    /// После ручной блокировки ждать «ушёл и вернулся» или нажатия клавиши/клика.
    public var delayUnlockAfterManualLock: Bool = true
    /// Порог косинусного сходства для «совпало» (зависит от модели; для ArcFace/AdaFace разумно 0.45–0.60).
    public var matchThreshold: Float = 0.52
    /// Минимальный отрыв лучшего лица от второго (если у разных людей похожие оценки — отказ).
    public var ambiguityMargin: Float = 0.08
    /// Сколько совпавших кадров нужно (K) в окне из N качественных кадров.
    public var quorumFrames: Int = 3
    public var windowFrames: Int = 6
    /// Неудачных попыток подряд до блокировки (до ручного ввода пароля).
    public var maxFailedAttempts: Int = 5
    /// Требовать моргание (EAR) как дополнительную проверку живости.
    public var requireBlink: Bool = false
    /// Требовать микродвижения точек лица (защита от фото/стоп-кадра).
    public var requireMotion: Bool = true
    /// Порог «живости» внешней PAD-модели (если подключена), 0…1.
    public var antiSpoofThreshold: Float = 0.5
    /// Индекс класса «живое лицо» на выходе PAD-модели (если выход — вектор классов).
    public var antiSpoofLiveClassIndex: Int = 0
    /// Выключать камеру на экране блокировки, если лица нет столько секунд.
    public var idleCameraTimeoutSeconds: Double = 120
    /// Требовать пароль/Touch ID, если с последнего ручного входа прошло больше (0 = выкл).
    public var reauthIntervalSeconds: Double = 0
    /// Разрешить внешние камеры (по умолчанию только встроенная камера Apple).
    public var allowExternalCameras: Bool = false
    /// Максимальный поворот головы (градусы) для учёта кадра.
    public var maxPoseDegrees: Double = 25
    /// Минимальная ширина лица в пикселях кадра.
    public var minFaceWidthPixels: Double = 90
    /// Пауза между символами при вводе пароля, мс.
    public var interKeyDelayMs: Double = 12

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FaceUnlockSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T {
            guard let value = try? c.decodeIfPresent(T.self, forKey: k) else { return def }
            return value
        }
        enabled = v(.enabled, d.enabled)
        delayUnlockAfterManualLock = v(.delayUnlockAfterManualLock, d.delayUnlockAfterManualLock)
        matchThreshold = v(.matchThreshold, d.matchThreshold)
        ambiguityMargin = v(.ambiguityMargin, d.ambiguityMargin)
        quorumFrames = v(.quorumFrames, d.quorumFrames)
        windowFrames = v(.windowFrames, d.windowFrames)
        maxFailedAttempts = v(.maxFailedAttempts, d.maxFailedAttempts)
        requireBlink = v(.requireBlink, d.requireBlink)
        requireMotion = v(.requireMotion, d.requireMotion)
        antiSpoofThreshold = v(.antiSpoofThreshold, d.antiSpoofThreshold)
        antiSpoofLiveClassIndex = v(.antiSpoofLiveClassIndex, d.antiSpoofLiveClassIndex)
        idleCameraTimeoutSeconds = v(.idleCameraTimeoutSeconds, d.idleCameraTimeoutSeconds)
        reauthIntervalSeconds = v(.reauthIntervalSeconds, d.reauthIntervalSeconds)
        allowExternalCameras = v(.allowExternalCameras, d.allowExternalCameras)
        maxPoseDegrees = v(.maxPoseDegrees, d.maxPoseDegrees)
        minFaceWidthPixels = v(.minFaceWidthPixels, d.minFaceWidthPixels)
        interKeyDelayMs = v(.interKeyDelayMs, d.interKeyDelayMs)
        sanitize()
    }

    /// Приводит значения к безопасным диапазонам (файл настроек мог быть отредактирован вручную).
    public mutating func sanitize() {
        matchThreshold = min(max(matchThreshold, 0.30), 0.95)
        ambiguityMargin = min(max(ambiguityMargin, 0), 0.5)
        windowFrames = min(max(windowFrames, 2), 30)
        quorumFrames = min(max(quorumFrames, 2), windowFrames)
        maxFailedAttempts = min(max(maxFailedAttempts, 1), 10)
        antiSpoofThreshold = min(max(antiSpoofThreshold, 0), 1)
        antiSpoofLiveClassIndex = max(antiSpoofLiveClassIndex, 0)
        idleCameraTimeoutSeconds = min(max(idleCameraTimeoutSeconds, 15), 900)
        reauthIntervalSeconds = max(reauthIntervalSeconds, 0)
        maxPoseDegrees = min(max(maxPoseDegrees, 5), 45)
        minFaceWidthPixels = min(max(minFaceWidthPixels, 40), 1000)
        interKeyDelayMs = min(max(interKeyDelayMs, 2), 100)
    }
}

/// Пути к файлам приложения.
public enum FaceUnlockPaths {
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FaceUnlock", isDirectory: true)
    }
    public static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    public static var stateFile: URL { supportDirectory.appendingPathComponent("state.json") }
    public static var templatesFile: URL { supportDirectory.appendingPathComponent("templates.enc") }
    public static var eventsLog: URL { supportDirectory.appendingPathComponent("events.jsonl") }
    public static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }

    /// Создаёт каталог с правами 0700.
    public static func ensureSupportDirectory() throws {
        let fm = FileManager.default
        for dir in [supportDirectory, modelsDirectory] where !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDirectory.path)
    }
}

/// Простое JSON-хранилище с атомарной записью и правами 0600.
public enum JSONFileStore {
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: data)
    }

    public static func save<T: Encodable>(_ value: T, to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try writeSecure(try enc.encode(value), to: url)
    }

    public static func writeSecure(_ data: Data, to url: URL) throws {
        try FaceUnlockPaths.ensureSupportDirectory()
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
