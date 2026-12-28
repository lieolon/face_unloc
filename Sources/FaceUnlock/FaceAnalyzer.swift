import CoreGraphics
import CoreImage
import CoreVideo
import FaceUnlockCore
import Foundation
import Vision

/// Найденное и выровненное лицо на кадре.
struct FaceSample {
    /// 5 опорных точек в пикселях кадра, начало координат — левый верхний угол.
    var points: [Point2]
    var faceWidth: Double
    var yawDegrees: Double
    var pitchDegrees: Double
    var rollDegrees: Double
    /// Средняя открытость глаз (nil — Vision не дал контур).
    var eyeOpenness: Double?
    /// Ошибка совмещения точек с эталоном (пиксели в масштабе 112×112).
    var alignmentResidual: Double
    /// Выровненное лицо 112×112 RGBA8 (premultipliedLast).
    var aligned: AlignedFace
    var faceCount: Int
}

/// Выровненный кроп лица: байты RGBA + CGImage.
struct AlignedFace {
    let width: Int
    let height: Int
    let rgba: [UInt8]
    let image: CGImage
}

enum FaceAnalysisResult {
    case noFace
    case rejected(String, faceCount: Int)
    case face(FaceSample)
}

/// Детекция лица и точек через Vision + выравнивание подобием к эталону ArcFace.
final class FaceAnalyzer {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    var outputSize = 112

    func analyze(_ pixelBuffer: CVPixelBuffer, maxPoseDegrees: Double, minFaceWidth: Double) -> FaceAnalysisResult {
        let width = Double(CVPixelBufferGetWidth(pixelBuffer))
        let height = Double(CVPixelBufferGetHeight(pixelBuffer))
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do { try handler.perform([request]) } catch { return .noFace }
        let faces = request.results ?? []
        guard !faces.isEmpty else { return .noFace }

        // Берём самое крупное лицо.
        guard let face = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let lm = face.landmarks else { return .rejected("no-landmarks", faceCount: faces.count) }
        let size = CGSize(width: width, height: height)
        let faceWidth = face.boundingBox.width * width
        guard faceWidth >= minFaceWidth else { return .rejected("too-small", faceCount: faces.count) }


        // Vision отдаёт координаты с началом внизу слева — переворачиваем Y.
        func pts(_ region: VNFaceLandmarkRegion2D?) -> [Point2] {
            guard let region else { return [] }
            return region.pointsInImage(imageSize: size).map { Point2(Double($0.x), height - Double($0.y)) }
        }
        func center(_ p: [Point2]) -> Point2? {
            guard !p.isEmpty else { return nil }
            return Point2(p.map(\.x).reduce(0, +) / Double(p.count), p.map(\.y).reduce(0, +) / Double(p.count))
        }

        let leftEye = pts(lm.leftEye), rightEye = pts(lm.rightEye)
        let eyeA = center(pts(lm.leftPupil)) ?? center(leftEye)
        let eyeB = center(pts(lm.rightPupil)) ?? center(rightEye)
        // Нос: центр области носа. Нижняя точка «гребня» (noseCrest) у Vision нестабильна по X
        // (±0.2–0.35 межглазного расстояния даже анфас), центр области — стабилен.
        let nose = center(pts(lm.nose)) ?? pts(lm.noseCrest).max(by: { $0.y < $1.y })
        let lips = pts(lm.outerLips)
        let mouthA = lips.min(by: { $0.x < $1.x })
        let mouthB = lips.max(by: { $0.x < $1.x })
        guard let eyeA, let eyeB, let nose, let mouthA, let mouthB else {
            return .rejected("landmarks-incomplete", faceCount: faces.count)
        }
        let five = FaceAlignment.canonicalFivePoints(eyeA: eyeA, eyeB: eyeB, nose: nose, mouthA: mouthA, mouthB: mouthB)
        // Поза — по своим точкам: Vision отдаёт yaw ступенями по 45°, а pitch часто 0.
        guard let pose = FaceAlignment.estimatePose(five) else { return .rejected("pose", faceCount: faces.count) }
        let yaw = pose.yaw, pitch = pose.pitch, roll = pose.roll
        guard abs(yaw) <= maxPoseDegrees, abs(pitch) <= maxPoseDegrees else {
            return .rejected("pose", faceCount: faces.count)
        }

        let scale = Double(outputSize) / 112.0
        let ref = FaceAlignment.arcFaceReference112.map { Point2($0.x * scale, $0.y * scale) }
        guard let transform = FaceAlignment.similarityTransform(from: five, to: ref) else {
            return .rejected("alignment", faceCount: faces.count)
        }
        let residual = FaceAlignment.meanResidual(transform, src: five, dst: ref) / scale

        guard let frame = ciContext.createCGImage(CIImage(cvPixelBuffer: pixelBuffer), from: CGRect(origin: .zero, size: size)),
              let aligned = warp(frame, transform: transform) else {
            return .rejected("warp", faceCount: faces.count)
        }

        let openness = [leftEye, rightEye].compactMap { EyeMetrics.openness(contour: $0) }
        return .face(FaceSample(
            points: five,
            faceWidth: faceWidth,
            yawDegrees: yaw,
            pitchDegrees: pitch,
            rollDegrees: roll,
            eyeOpenness: openness.isEmpty ? nil : openness.reduce(0, +) / Double(openness.count),
            alignmentResidual: residual,
            aligned: aligned,
            faceCount: faces.count
        ))
    }

    /// Загружает всё нужное для разбора кадра (Vision, CoreImage) на пустой картинке.
    /// Возвращает пустой кроп для прогрева модели распознавания.
    func warmUp() -> AlignedFace? {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, attrs, &pb) == kCVReturnSuccess, let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) { memset(base, 128, CVPixelBufferGetDataSize(pb)) }
        CVPixelBufferUnlockBaseAddress(pb, [])
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        // Рамка задана вручную: иначе без лица в кадре модель точек не загрузится.
        request.inputFaceObservations = [VNFaceObservation(boundingBox: CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.4))]
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        let detect = VNDetectFaceRectanglesRequest()
        try? handler.perform([detect, request])
        guard let frame = ciContext.createCGImage(CIImage(cvPixelBuffer: pb), from: CGRect(x: 0, y: 0, width: 640, height: 480)) else { return nil }
        return warp(frame, transform: Affine2D(a: 0.2, b: 0, c: 0, d: 0.2, tx: 0, ty: 0))
    }

    /// Аффинное «вырезание» лица: transform переводит координаты кадра (верх-лево) в координаты кропа.
    private func warp(_ image: CGImage, transform t: Affine2D) -> AlignedFace? {
        let n = outputSize
        var buffer = [UInt8](repeating: 0, count: n * n * 4)
        let made: CGImage? = buffer.withUnsafeMutableBytes { raw -> CGImage? in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.interpolationQuality = .high
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
            // Переходим в систему «верх-лево» кропа.
            ctx.translateBy(x: 0, y: CGFloat(n))
            ctx.scaleBy(x: 1, y: -1)
            // Применяем преобразование кадр → кроп.
            ctx.concatenate(CGAffineTransform(a: t.a, b: t.c, c: t.b, d: t.d, tx: t.tx, ty: t.ty))
            // Рисуем кадр в системе «верх-лево» кадра (локальный переворот, чтобы картинка не была вверх ногами).
            let h = CGFloat(image.height)
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: h))
            return ctx.makeImage()
        }
        guard let made else { return nil }
        return AlignedFace(width: n, height: n, rgba: buffer, image: made)
    }
}
