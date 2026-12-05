import CryptoKit
import Foundation

/// Шаблон одного лица: набор L2-нормированных эмбеддингов, снятых в разных позах.
public struct FaceTemplate: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var modelIdentifier: String
    public var embeddings: [[Float]]

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), modelIdentifier: String, embeddings: [[Float]]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.modelIdentifier = modelIdentifier
        self.embeddings = embeddings.map(VectorMath.l2Normalized)
    }

    /// Сходство с этим лицом: среднее из двух лучших совпадений по эмбеддингам
    /// (устойчивее, чем максимум, к одиночному «везучему» выбросу).
    public func similarity(to probe: [Float]) -> Float {
        let sims = embeddings.map { VectorMath.cosine($0, probe) }.sorted(by: >)
        guard let first = sims.first else { return -1 }
        guard sims.count > 1 else { return first }
        return (first + sims[1]) / 2
    }
}

public struct TemplateDatabase: Codable, Equatable, Sendable {
    public var version = 1
    public var faces: [FaceTemplate] = []
    public init(faces: [FaceTemplate] = []) { self.faces = faces }
}

public enum TemplateCryptoError: Error, Equatable {
    case corrupted
    case wrongKey
}

/// AES-256-GCM шифрование базы шаблонов. Ключ хранится вне файла (Keychain).
public enum TemplateCrypto {
    static let aad = Data("FaceUnlock.templates.v1".utf8)

    public static func seal(_ db: TemplateDatabase, key: SymmetricKey) throws -> Data {
        var plain = try JSONEncoder().encode(db)
        defer { plain.resetBytes(in: 0..<plain.count) }
        let box = try AES.GCM.seal(plain, using: key, authenticating: aad)
        guard let combined = box.combined else { throw TemplateCryptoError.corrupted }
        return combined
    }

    public static func open(_ data: Data, key: SymmetricKey) throws -> TemplateDatabase {
        let box: AES.GCM.SealedBox
        do { box = try AES.GCM.SealedBox(combined: data) } catch { throw TemplateCryptoError.corrupted }
        var plain: Data
        do { plain = try AES.GCM.open(box, using: key, authenticating: aad) } catch { throw TemplateCryptoError.wrongKey }
        defer { plain.resetBytes(in: 0..<plain.count) }
        do { return try JSONDecoder().decode(TemplateDatabase.self, from: plain) } catch { throw TemplateCryptoError.corrupted }
    }
}

/// Отбор эмбеддингов при регистрации: выбрасываем выбросы (плохие кадры, чужое лицо в кадре).
public enum EnrollmentCurator {
    public static func curate(_ embeddings: [[Float]], minAgreement: Float = 0.45, maxCount: Int = 24) -> [[Float]] {
        let normalized = embeddings.map(VectorMath.l2Normalized)
        guard normalized.count >= 3 else { return normalized }
        let center = VectorMath.l2Normalized(VectorMath.mean(normalized))
        let scored = normalized.map { ($0, VectorMath.cosine($0, center)) }
            .filter { $0.1 >= minAgreement }
            .sorted { $0.1 > $1.1 }
        // Берём равномерно по рангу, чтобы сохранить разнообразие поз, а не только «самые центральные».
        guard scored.count > maxCount else { return scored.map(\.0) }
        let step = Double(scored.count) / Double(maxCount)
        return (0..<maxCount).map { scored[Int(Double($0) * step)].0 }
    }
}
