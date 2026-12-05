import Foundation

/// Отношение высоты глаза к ширине по контуру глаза (аналог EAR).
/// Для открытого глаза ≈ 0.25–0.40, для закрытого заметно меньше.
public enum EyeMetrics {
    public static func openness(contour: [Point2]) -> Double? {
        guard contour.count >= 4 else { return nil }
        // Ширина — самая длинная пара точек по X (уголки глаза).
        guard let left = contour.min(by: { $0.x < $1.x }),
              let right = contour.max(by: { $0.x < $1.x }) else { return nil }
        let width = left.distance(to: right)
        guard width > 1e-6 else { return nil }
        // Высота — разброс точек перпендикулярно оси глаза (устойчиво к наклону головы).
        let ux = (right.x - left.x) / width, uy = (right.y - left.y) / width
        var minN = Double.infinity, maxN = -Double.infinity
        for p in contour {
            let n = -(p.x - left.x) * uy + (p.y - left.y) * ux
            minN = min(minN, n); maxN = max(maxN, n)
        }
        return (maxN - minN) / width
    }
}

/// Детектор моргания: глаз «закрылся» относительно своей базовой (открытой) величины и открылся обратно.
public struct BlinkDetector: Sendable {
    public private(set) var baseline: Double?
    public private(set) var blinkCount = 0
    private var closedFrames = 0
    private var samples = 0

    /// Доля от базовой открытости, ниже которой глаз считается закрытым.
    public var closedRatio: Double = 0.62
    /// Доля, выше которой глаз снова считается открытым.
    public var reopenRatio: Double = 0.85

    public init() {}

    public mutating func reset() { self = BlinkDetector() }

    /// Возвращает `true`, если на этом кадре завершилось моргание.
    @discardableResult
    public mutating func update(openness: Double) -> Bool {
        guard openness.isFinite, openness > 0 else { return false }
        samples += 1
        guard let base = baseline else {
            baseline = openness
            return false
        }
        let ratio = openness / base
        if ratio < closedRatio {
            closedFrames += 1
            return false
        }
        // Базу обновляем только по открытым глазам (медленное скользящее среднее).
        if ratio > reopenRatio {
            let completed = closedFrames > 0 && closedFrames <= 12
            closedFrames = 0
            baseline = base * 0.9 + openness * 0.1
            if completed { blinkCount += 1 }
            return completed
        }
        return false
    }
}

/// Анализ «живости» по последовательности кадров без нейросети:
/// - стоп-кадр/фото: эмбеддинги соседних кадров почти идентичны И точки лица не двигаются;
/// - микродвижения: живой человек всегда немного двигается, нормированный разброс точек > порога.
public struct MotionLivenessAnalyzer: Sendable {
    public struct Verdict: Equatable, Sendable {
        public var frozenReplaySuspected: Bool
        public var motionObserved: Bool
        public var samples: Int
    }

    /// Порог «идентичности» соседних эмбеддингов.
    public var frozenEmbeddingCosine: Float = 0.9998
    /// Минимальный средний сдвиг точек (в долях межглазного расстояния) между кадрами для «есть движение».
    public var minMotion: Double = 0.004
    /// Сдвиг меньше этого считается «точки замерли».
    public var frozenMotion: Double = 0.0007
    public var historyLimit = 12

    private var embeddings: [[Float]] = []
    private var landmarks: [[Point2]] = []

    public init() {}

    public mutating func reset() {
        embeddings.removeAll(); landmarks.removeAll()
    }

    /// `points` — те же 5 опорных точек, в пикселях кадра.
    public mutating func add(embedding: [Float], points: [Point2]) {
        embeddings.append(embedding)
        landmarks.append(points)
        if embeddings.count > historyLimit { embeddings.removeFirst() }
        if landmarks.count > historyLimit { landmarks.removeFirst() }
    }

    public var verdict: Verdict {
        let n = landmarks.count
        guard n >= 2 else { return Verdict(frozenReplaySuspected: false, motionObserved: false, samples: n) }
        var frozenPairs = 0
        var motions: [Double] = []
        for i in 1..<n {
            let m = Self.normalizedMotion(landmarks[i - 1], landmarks[i])
            motions.append(m)
            let cos = VectorMath.cosine(embeddings[i - 1], embeddings[i])
            if cos >= frozenEmbeddingCosine && m <= frozenMotion { frozenPairs += 1 }
        }
        let meanMotion = motions.reduce(0, +) / Double(motions.count)
        return Verdict(
            frozenReplaySuspected: frozenPairs >= max(1, (n - 1) / 2),
            motionObserved: meanMotion >= minMotion,
            samples: n
        )
    }

    static func normalizedMotion(_ a: [Point2], _ b: [Point2]) -> Double {
        guard a.count == b.count, a.count >= 2 else { return 0 }
        let iod = max(a[0].distance(to: a[1]), 1e-6)
        // Убираем общий сдвиг (движение головы целиком камерой ловится хорошо, а у фото на экране
        // при движении руки тоже есть сдвиг) — считаем деформацию относительно центроида.
        func centered(_ p: [Point2]) -> [Point2] {
            let cx = p.map(\.x).reduce(0, +) / Double(p.count)
            let cy = p.map(\.y).reduce(0, +) / Double(p.count)
            return p.map { Point2($0.x - cx, $0.y - cy) }
        }
        let ca = centered(a), cb = centered(b)
        var sum = 0.0
        for i in 0..<ca.count { sum += ca[i].distance(to: cb[i]) }
        return sum / Double(ca.count) / iod
    }
}
