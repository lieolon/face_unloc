import Foundation

/// Разбиение пароля на «символы» для посимвольного ввода через Unicode-события клавиатуры.
/// Суррогатные пары и составные символы (например, «й» как и + ◌̆) уходят одним событием.
public enum KeystrokePlan {
    public static func utf16Chunks(fromUTF8 data: Data) -> [[UInt16]]? {
        guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        // Перевод строки/табуляция в пароле изменили бы поведение поля — не поддерживаем.
        guard !s.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return s.map { Array(String($0).utf16) }
    }

    /// Затирает массивы кодов после ввода.
    public static func wipe(_ chunks: inout [[UInt16]]) {
        for i in chunks.indices {
            for j in chunks[i].indices { chunks[i][j] = 0 }
        }
        chunks.removeAll()
    }
}
