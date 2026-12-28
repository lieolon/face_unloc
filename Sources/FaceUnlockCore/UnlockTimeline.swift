import Foundation

/// Хронометраж одного включения камеры на экране блокировки: миллисекунды от старта до каждого этапа
/// и счётчики кадров. Ни изображений, ни векторов лиц здесь нет.
public struct UnlockTimeline: Sendable {
    public enum Stage: String, CaseIterable, Sendable {
        case modelReady, cameraStarted, firstFrame, firstFace, firstGoodFrame, gateOpen, quorum, matched, typed
    }

    public let startedAt: TimeInterval
    public private(set) var stages: [Stage: Int] = [:]
    /// Итог обработки кадров: noFace, analyzed, причины отбраковки.
    public private(set) var frames: [String: Int] = [:]
    public private(set) var firstGoodFrameMs: Double?
    public private(set) var slowestFrameMs: Double = 0

    public init(startedAt: TimeInterval) { self.startedAt = startedAt }

    /// Запоминается только первое наступление этапа.
    public mutating func mark(_ stage: Stage, at t: TimeInterval) {
        if stages[stage] == nil { stages[stage] = milliseconds(at: t) }
    }

    /// Обработан кадр: `kind` — noFace, analyzed или причина отбраковки, `elapsedMs` — время обработки.
    public mutating func noteFrame(kind: String, elapsedMs: Double) {
        frames[kind, default: 0] += 1
        slowestFrameMs = max(slowestFrameMs, elapsedMs)
        if kind == "analyzed", firstGoodFrameMs == nil { firstGoodFrameMs = elapsedMs }
    }

    /// Поля для журнала событий.
    public func fields(endedAt t: TimeInterval) -> [String: Any] {
        var out: [String: Any] = ["totalMs": milliseconds(at: t), "frames": frames, "slowestFrameMs": Int(slowestFrameMs.rounded())]
        for (stage, ms) in stages { out[stage.rawValue + "Ms"] = ms }
        if let firstGoodFrameMs { out["firstGoodFrameTookMs"] = Int(firstGoodFrameMs.rounded()) }
        return out
    }

    private func milliseconds(at t: TimeInterval) -> Int { Int(((t - startedAt) * 1000).rounded()) }
}
