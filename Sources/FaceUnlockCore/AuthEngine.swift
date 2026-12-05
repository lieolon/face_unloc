import Foundation

/// Сигналы живости на текущий момент.
public struct LivenessSnapshot: Equatable, Sendable {
    public var frozenReplaySuspected: Bool
    public var motionObserved: Bool
    public var blinkObserved: Bool
    public init(frozenReplaySuspected: Bool = false, motionObserved: Bool = false, blinkObserved: Bool = false) {
        self.frozenReplaySuspected = frozenReplaySuspected
        self.motionObserved = motionObserved
        self.blinkObserved = blinkObserved
    }
}

/// Результат обработки одного качественного кадра.
public struct FrameEvidence: Sendable {
    /// Сходство с каждым зарегистрированным лицом.
    public var scores: [UUID: Float]
    /// Оценка «живое лицо» от PAD-модели (nil — модель не подключена).
    public var padLiveScore: Float?
    public var liveness: LivenessSnapshot
    public var timestamp: TimeInterval

    public init(scores: [UUID: Float], padLiveScore: Float? = nil, liveness: LivenessSnapshot, timestamp: TimeInterval) {
        self.scores = scores
        self.padLiveScore = padLiveScore
        self.liveness = liveness
        self.timestamp = timestamp
    }
}

public enum AuthDecision: Equatable, Sendable {
    case pending(reason: String)
    case unlock(faceID: UUID, score: Float)
    /// Лицо в кадре, но не совпало — считается неудачной попыткой.
    case noMatch(bestScore: Float)
    /// Подозрение на подделку (фото, стоп-кадр, PAD, нет признаков жизни) — тоже неудачная попытка.
    case spoofSuspected(reason: String)
}

/// Принятие решения по последовательности кадров: кворум K из N, однозначность, живость.
/// Чистая логика без камеры — тестируется юнит-тестами.
public struct AuthEngine: Sendable {
    public struct Config: Equatable, Sendable {
        public var matchThreshold: Float
        public var ambiguityMargin: Float
        public var quorum: Int
        public var window: Int
        public var requireMotion: Bool
        public var requireBlink: Bool
        public var padThreshold: Float
        /// Сколько ждать признаков живости после подтверждения личности.
        public var livenessTimeout: TimeInterval

        public init(settings: FaceUnlockSettings, livenessTimeout: TimeInterval = 6) {
            matchThreshold = settings.matchThreshold
            ambiguityMargin = settings.ambiguityMargin
            quorum = settings.quorumFrames
            window = settings.windowFrames
            requireMotion = settings.requireMotion
            requireBlink = settings.requireBlink
            padThreshold = settings.antiSpoofThreshold
            self.livenessTimeout = livenessTimeout
        }
    }

    private struct Entry {
        var matched: UUID?
        var best: Float
        var padFailed: Bool
    }

    public let config: Config
    private var entries: [Entry] = []
    private var identityConfirmedAt: TimeInterval?

    public init(config: Config) { self.config = config }

    public mutating func reset() {
        entries.removeAll()
        identityConfirmedAt = nil
    }

    public mutating func process(_ ev: FrameEvidence) -> AuthDecision {
        if ev.liveness.frozenReplaySuspected {
            reset()
            return .spoofSuspected(reason: "frozen-frame")
        }

        let ranked = ev.scores.sorted { $0.value > $1.value }
        let best = ranked.first
        let second = ranked.dropFirst().first?.value ?? -1
        var matched: UUID?
        if let best, best.value >= config.matchThreshold, best.value - second >= config.ambiguityMargin || second < config.matchThreshold - config.ambiguityMargin {
            matched = best.key
        }
        let padFailed = ev.padLiveScore.map { $0 < config.padThreshold } ?? false
        entries.append(Entry(matched: padFailed ? nil : matched, best: best?.value ?? -1, padFailed: padFailed))
        if entries.count > config.window { entries.removeFirst(entries.count - config.window) }

        // PAD отверг кворум кадров — атака.
        if entries.filter(\.padFailed).count >= config.quorum {
            reset()
            return .spoofSuspected(reason: "pad-model")
        }

        // Голосование за личность внутри окна.
        var votes: [UUID: Int] = [:]
        for e in entries { if let id = e.matched { votes[id, default: 0] += 1 } }
        if let (winner, count) = votes.max(by: { $0.value < $1.value }), count >= config.quorum {
            // Если в окне есть голоса за другое лицо — неоднозначно, ждём.
            if votes.count > 1 {
                return .pending(reason: "ambiguous-identity")
            }
            let confirmedAt = identityConfirmedAt ?? ev.timestamp
            identityConfirmedAt = confirmedAt
            let motionOK = !config.requireMotion || ev.liveness.motionObserved
            let blinkOK = !config.requireBlink || ev.liveness.blinkObserved
            if motionOK && blinkOK {
                let scores = entries.filter { $0.matched == winner }.map(\.best)
                let avg = scores.reduce(0, +) / Float(scores.count)
                reset()
                return .unlock(faceID: winner, score: avg)
            }
            if ev.timestamp - confirmedAt > config.livenessTimeout {
                reset()
                return .spoofSuspected(reason: motionOK ? "no-blink" : "no-motion")
            }
            return .pending(reason: motionOK ? "waiting-blink" : "waiting-motion")
        }

        // Окно заполнено, кворум недостижим — неудачная попытка.
        let matchedCount = votes.values.max() ?? 0
        if entries.count >= config.window && matchedCount + (config.window - entries.count) < config.quorum {
            let bestScore = entries.map(\.best).max() ?? -1
            reset()
            return .noMatch(bestScore: bestScore)
        }
        return .pending(reason: "collecting")
    }
}
