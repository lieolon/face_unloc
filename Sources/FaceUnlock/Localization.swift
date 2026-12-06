import Foundation

/// Язык интерфейса: русский или английский.
/// По умолчанию — как в системе (русский для ru/uk/be/kk, иначе английский). Можно переопределить
/// в настройках (`UserDefaults` «uiLanguage») или переменной окружения FACEUNLOCK_LANG=ru|en.
enum UILanguage: String, CaseIterable {
    case ru, en

    static let defaultsKey = "uiLanguage"

    /// Выбор пользователя: nil — как в системе.
    static var override: UILanguage? {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(UILanguage.init(rawValue:)) }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: defaultsKey)
            cached = nil
        }
    }

    private nonisolated(unsafe) static var cached: UILanguage?

    static var current: UILanguage {
        if let cached { return cached }
        let lang: UILanguage
        if let env = ProcessInfo.processInfo.environment["FACEUNLOCK_LANG"].flatMap(UILanguage.init(rawValue:)) {
            lang = env
        } else if let o = override {
            lang = o
        } else {
            let first = Locale.preferredLanguages.first?.lowercased() ?? "en"
            lang = ["ru", "uk", "be", "kk"].contains(where: { first.hasPrefix($0) }) ? .ru : .en
        }
        cached = lang
        return lang
    }
}

/// Строка интерфейса на двух языках: `L("Готово", "Done")`.
@inline(__always)
func L(_ ru: String, _ en: String) -> String {
    UILanguage.current == .ru ? ru : en
}
