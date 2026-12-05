import Foundation

public struct Point2: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static func - (a: Point2, b: Point2) -> Point2 { Point2(a.x - b.x, a.y - b.y) }
    public static func + (a: Point2, b: Point2) -> Point2 { Point2(a.x + b.x, a.y + b.y) }
    public func distance(to o: Point2) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)).squareRoot() }
}

public enum VectorMath {
    public static func l2Normalized(_ v: [Float]) -> [Float] {
        var sum: Float = 0
        for x in v { sum += x * x }
        let n = sum.squareRoot()
        guard n > 1e-12, n.isFinite else { return v.map { _ in 0 } }
        return v.map { $0 / n }
    }

    /// Косинусное сходство. Для L2-нормированных векторов — просто скалярное произведение.
    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        let d = (na * nb).squareRoot()
        guard d > 1e-12 else { return -1 }
        return dot / d
    }

    public static func mean(_ vs: [[Float]]) -> [Float] {
        guard let first = vs.first else { return [] }
        var acc = [Float](repeating: 0, count: first.count)
        for v in vs where v.count == acc.count {
            for i in 0..<acc.count { acc[i] += v[i] }
        }
        let n = Float(vs.count)
        return acc.map { $0 / n }
    }
}

/// Аффинное преобразование 2×3: x' = a·x + b·y + tx; y' = c·x + d·y + ty.
public struct Affine2D: Equatable, Sendable {
    public var a, b, c, d, tx, ty: Double
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    public func apply(_ p: Point2) -> Point2 {
        Point2(a * p.x + b * p.y + tx, c * p.x + d * p.y + ty)
    }
    public var scale: Double { (a * d - b * c).magnitude.squareRoot() }
}

public enum FaceAlignment {
    /// Эталонные 5 точек для кропа 112×112 (стандарт ArcFace/InsightFace), система координат
    /// «левый верхний угол». Порядок: глаз слева на изображении, глаз справа, кончик носа,
    /// угол рта слева, угол рта справа.
    public static let arcFaceReference112: [Point2] = [
        Point2(38.2946, 51.6963),
        Point2(73.5318, 51.5014),
        Point2(56.0252, 71.7366),
        Point2(41.5493, 92.3655),
        Point2(70.7299, 92.2041),
    ]

    /// Оценка преобразования подобия (поворот + равномерный масштаб + сдвиг) методом наименьших
    /// квадратов (Umeyama, без отражения), переводящего `src` в `dst`.
    public static func similarityTransform(from src: [Point2], to dst: [Point2]) -> Affine2D? {
        guard src.count == dst.count, src.count >= 2 else { return nil }
        let n = Double(src.count)
        var ms = Point2(0, 0), md = Point2(0, 0)
        for i in 0..<src.count { ms = ms + src[i]; md = md + dst[i] }
        ms = Point2(ms.x / n, ms.y / n)
        md = Point2(md.x / n, md.y / n)

        // Для 2D подобия решение в замкнутой форме:
        // a = Σ(sx·dx + sy·dy)/Σ|s|², b = Σ(sx·dy − sy·dx)/Σ|s|²
        var num1 = 0.0, num2 = 0.0, den = 0.0
        for i in 0..<src.count {
            let s = src[i] - ms
            let d = dst[i] - md
            num1 += s.x * d.x + s.y * d.y
            num2 += s.x * d.y - s.y * d.x
            den += s.x * s.x + s.y * s.y
        }
        guard den > 1e-9 else { return nil }
        let a = num1 / den
        let b = num2 / den
        // Матрица [[a, -b], [b, a]]
        let tx = md.x - (a * ms.x - b * ms.y)
        let ty = md.y - (b * ms.x + a * ms.y)
        return Affine2D(a: a, b: -b, c: b, d: a, tx: tx, ty: ty)
    }

    /// Средняя ошибка совмещения в пикселях эталона — индикатор плохих точек лица.
    public static func meanResidual(_ t: Affine2D, src: [Point2], dst: [Point2]) -> Double {
        guard src.count == dst.count, !src.isEmpty else { return .infinity }
        var sum = 0.0
        for i in 0..<src.count { sum += t.apply(src[i]).distance(to: dst[i]) }
        return sum / Double(src.count)
    }

    /// Оценка позы головы по 5 точкам (в порядке эталона; нос — центр области носа). Vision отдаёт yaw ступенями по 45°,
    /// а pitch часто 0 — поэтому считаем сами:
    ///  - yaw: смещение кончика носа от середины глаз вдоль линии глаз, в долях межглазного расстояния;
    ///  - pitch: где нос между линией глаз и линией рта (у эталона ≈ 0.495);
    ///  - roll: наклон линии глаз.
    /// Знаки условные (одинаковые при регистрации и проверке); масштаб подобран так, чтобы
    /// ~30° поворота давали ~30 «градусов».
    public struct Pose: Equatable, Sendable {
        public var yaw: Double
        public var pitch: Double
        public var roll: Double
    }

    public static let referenceNoseRatio = 0.495

    public static func estimatePose(_ p: [Point2]) -> Pose? {
        guard p.count == 5 else { return nil }
        let eyeMid = Point2((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2)
        let mouthMid = Point2((p[3].x + p[4].x) / 2, (p[3].y + p[4].y) / 2)
        let iod = p[0].distance(to: p[1])
        guard iod > 1e-6 else { return nil }
        let ux = (p[1].x - p[0].x) / iod, uy = (p[1].y - p[0].y) / iod   // ось глаз
        let nx = -uy, ny = ux                                             // нормаль (вниз по лицу)
        let nose = p[2] - eyeMid
        let mouth = mouthMid - eyeMid
        let horizontal = (nose.x * ux + nose.y * uy) / iod
        let noseDown = nose.x * nx + nose.y * ny
        let mouthDown = mouth.x * nx + mouth.y * ny
        guard mouthDown > 1e-6 else { return nil }
        let ratio = noseDown / mouthDown
        return Pose(
            // Центр области носа выступает примерно на 0.35 межглазного расстояния:
            // сдвиг ≈ 0.35·sin(yaw) → ~0.175 при 30°.
            yaw: horizontal * 170,
            pitch: (ratio - referenceNoseRatio) * 150,
            roll: atan2(uy, ux) * 180 / .pi
        )
    }

    /// Упорядочивает 5 точек так, как ожидает эталон: глаза и углы рта сортируются по X.
    public static func canonicalFivePoints(eyeA: Point2, eyeB: Point2, nose: Point2, mouthA: Point2, mouthB: Point2) -> [Point2] {
        let eyes = eyeA.x <= eyeB.x ? [eyeA, eyeB] : [eyeB, eyeA]
        let mouth = mouthA.x <= mouthB.x ? [mouthA, mouthB] : [mouthB, mouthA]
        return [eyes[0], eyes[1], nose, mouth[0], mouth[1]]
    }
}
