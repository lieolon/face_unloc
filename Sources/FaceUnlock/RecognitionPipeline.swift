import CoreVideo
import FaceUnlockCore
import Foundation

/// Отчёт по одному кадру (для агента, окна теста и регистрации).
struct FrameReport {
    enum Status: Equatable {
        case noFace
        case rejected(String)
        case analyzed

        var logName: String {
            switch self {
            case .noFace: return "noFace"
            case .rejected(let why): return why
            case .analyzed: return "analyzed"
            }
        }
    }
    var status: Status
    var faceCount = 0
    var sample: FaceSample?
    var embedding: [Float]?
    var scores: [UUID: Float] = [:]
    var padLiveScore: Float?
    var liveness = LivenessSnapshot()
    var eyeOpenness: Double?
    var blinkCount = 0
    var elapsedMs: Double = 0
}

/// Кадр → лицо → эмбеддинг → сходство + сигналы живости. Не потокобезопасен: вызывать с одной очереди.
final class RecognitionPipeline {
    let analyzer = FaceAnalyzer()
    let embedder: FaceEmbedder
    let antiSpoof: AntiSpoofModel?
    private(set) var templates: [FaceTemplate]
    private var settings: FaceUnlockSettings
    private var motion = MotionLivenessAnalyzer()
    private var blink = BlinkDetector()

    init(settings: FaceUnlockSettings, templates: [FaceTemplate]) throws {
        self.settings = settings
        let embedder = try FaceEmbedder()
        self.embedder = embedder
        antiSpoof = AntiSpoofModel(liveClassIndex: settings.antiSpoofLiveClassIndex)
        // Шаблоны от другой модели несравнимы — игнорируем их.
        let modelID = embedder.identifier
        self.templates = templates.filter { $0.modelIdentifier == modelID }
        if self.templates.count != templates.count {
            Log.event("templates-model-mismatch", ["ignored": templates.count - self.templates.count])
        }
    }

    func update(settings: FaceUnlockSettings, templates: [FaceTemplate]) {
        self.settings = settings
        self.templates = templates.filter { $0.modelIdentifier == embedder.identifier }
    }

    func resetLiveness() {
        motion.reset()
        blink.reset()
    }

    /// Прогрев моделей, пока включается камера: первый прогон после простоя в несколько раз дольше обычного.
    /// На решение не влияет — ни сходство, ни признаки живости не трогает.
    func warmUp() {
        guard let blank = analyzer.warmUp() else { return }
        _ = try? embedder.embed(blank)
        _ = antiSpoof?.liveScore(blank)
    }

    func process(_ pb: CVPixelBuffer, computeScores: Bool = true) -> FrameReport {
        let t0 = CFAbsoluteTimeGetCurrent()
        var report = FrameReport(status: .noFace)
        switch analyzer.analyze(pb, maxPoseDegrees: settings.maxPoseDegrees, minFaceWidth: settings.minFaceWidthPixels) {
        case .noFace:
            report.status = .noFace
        case .rejected(let why, let count):
            report.status = .rejected(why)
            report.faceCount = count
        case .face(let s):
            report.faceCount = s.faceCount
            report.sample = s
            report.eyeOpenness = s.eyeOpenness
            if s.alignmentResidual > 9 {
                report.status = .rejected("alignment-residual")
                break
            }
            guard let emb = try? embedder.embed(s.aligned) else {
                report.status = .rejected("embedder-failed")
                break
            }
            report.status = .analyzed
            report.embedding = emb
            if computeScores {
                for t in templates { report.scores[t.id] = t.similarity(to: emb) }
            }
            report.padLiveScore = antiSpoof?.liveScore(s.aligned)
            motion.add(embedding: emb, points: s.points)
            if let o = s.eyeOpenness { blink.update(openness: o) }
            let v = motion.verdict
            report.liveness = LivenessSnapshot(
                frozenReplaySuspected: v.frozenReplaySuspected,
                motionObserved: v.motionObserved,
                blinkObserved: blink.blinkCount > 0
            )
            report.blinkCount = blink.blinkCount
        }
        report.elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        return report
    }
}
