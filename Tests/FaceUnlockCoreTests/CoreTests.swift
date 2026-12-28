import CryptoKit
import XCTest
@testable import FaceUnlockCore

final class FaceMathTests: XCTestCase {
    func testSimilarityTransformRecoversKnownTransform() {
        let ref = FaceAlignment.arcFaceReference112
        // Берём «кадр»: эталон повернут на 12°, увеличен в 3.1 раза и сдвинут.
        let ang = 12.0 * .pi / 180, s = 3.1
        let src = ref.map { p in
            Point2(s * (cos(ang) * p.x - sin(ang) * p.y) + 400, s * (sin(ang) * p.x + cos(ang) * p.y) + 150)
        }
        let t = try! XCTUnwrap(FaceAlignment.similarityTransform(from: src, to: ref))
        XCTAssertLessThan(FaceAlignment.meanResidual(t, src: src, dst: ref), 1e-6)
        XCTAssertEqual(t.scale, 1 / s, accuracy: 1e-9)
    }

    func testPoseFromReferenceIsFrontal() {
        let pose = try! XCTUnwrap(FaceAlignment.estimatePose(FaceAlignment.arcFaceReference112))
        XCTAssertEqual(pose.yaw, 0, accuracy: 1)
        XCTAssertEqual(pose.pitch, 0, accuracy: 1)
        XCTAssertEqual(pose.roll, 0, accuracy: 1)
        // Нос смещён на треть межглазного расстояния — заметный поворот; поворот кадра на 20° меняет только roll.
        var turned = FaceAlignment.arcFaceReference112
        turned[2].x += 0.33 * 35.2
        XCTAssertGreaterThan(FaceAlignment.estimatePose(turned)!.yaw, 25)
        let a = 20.0 * .pi / 180
        let rotated = FaceAlignment.arcFaceReference112.map { Point2(cos(a) * $0.x - sin(a) * $0.y, sin(a) * $0.x + cos(a) * $0.y) }
        let rp = FaceAlignment.estimatePose(rotated)!
        XCTAssertEqual(rp.yaw, 0, accuracy: 1); XCTAssertEqual(rp.pitch, 0, accuracy: 1); XCTAssertEqual(rp.roll, 20, accuracy: 0.5)
    }

    func testCanonicalOrderSortsByX() {
        let pts = FaceAlignment.canonicalFivePoints(eyeA: Point2(80, 50), eyeB: Point2(30, 50), nose: Point2(55, 70), mouthA: Point2(75, 90), mouthB: Point2(35, 90))
        XCTAssertEqual(pts[0].x, 30); XCTAssertEqual(pts[1].x, 80)
        XCTAssertEqual(pts[3].x, 35); XCTAssertEqual(pts[4].x, 75)
    }

    func testCosine() {
        XCTAssertEqual(VectorMath.cosine([1, 0], [1, 0]), 1, accuracy: 1e-6)
        XCTAssertEqual(VectorMath.cosine([1, 0], [0, 1]), 0, accuracy: 1e-6)
        XCTAssertEqual(VectorMath.cosine([1, 0], [1]), -1)
        let n = VectorMath.l2Normalized([3, 4])
        XCTAssertEqual(n[0], 0.6, accuracy: 1e-6)
    }
}

final class LivenessTests: XCTestCase {
    func testEyeOpenness() {
        let open = [Point2(0, 0), Point2(5, -2), Point2(10, 0), Point2(5, 2)]
        let closed = [Point2(0, 0), Point2(5, -0.3), Point2(10, 0), Point2(5, 0.3)]
        XCTAssertEqual(EyeMetrics.openness(contour: open)!, 0.4, accuracy: 1e-9)
        XCTAssertLessThan(EyeMetrics.openness(contour: closed)!, 0.1)
    }

    func testBlinkDetected() {
        var b = BlinkDetector()
        for v in [0.35, 0.34, 0.36, 0.12, 0.10, 0.35] { b.update(openness: v) }
        XCTAssertEqual(b.blinkCount, 1)
    }

    func testNoBlinkWhenStable() {
        var b = BlinkDetector()
        for _ in 0..<30 { b.update(openness: 0.33) }
        XCTAssertEqual(b.blinkCount, 0)
    }

    func testFrozenReplayDetected() {
        var m = MotionLivenessAnalyzer()
        let e: [Float] = VectorMath.l2Normalized((0..<16).map { Float($0) })
        let pts = FaceAlignment.arcFaceReference112
        for _ in 0..<6 { m.add(embedding: e, points: pts) }
        XCTAssertTrue(m.verdict.frozenReplaySuspected)
        XCTAssertFalse(m.verdict.motionObserved)
    }

    func testLiveMotionObserved() {
        var m = MotionLivenessAnalyzer()
        var rng = SystemRandomNumberGenerator()
        for i in 0..<8 {
            let e: [Float] = VectorMath.l2Normalized((0..<16).map { Float($0) + Float.random(in: -0.3...0.3, using: &rng) })
            let pts = FaceAlignment.arcFaceReference112.map { Point2($0.x + Double(i % 2) * 0.6, $0.y + Double.random(in: -0.5...0.5, using: &rng)) }
            m.add(embedding: e, points: pts)
        }
        XCTAssertFalse(m.verdict.frozenReplaySuspected)
        XCTAssertTrue(m.verdict.motionObserved)
    }
}

final class AuthEngineTests: XCTestCase {
    let me = UUID(), other = UUID()

    func engine(_ mutate: (inout FaceUnlockSettings) -> Void = { _ in }) -> AuthEngine {
        var s = FaceUnlockSettings()
        s.matchThreshold = 0.5; s.quorumFrames = 3; s.windowFrames = 5; s.ambiguityMargin = 0.08
        mutate(&s)
        return AuthEngine(config: .init(settings: s))
    }

    let live = LivenessSnapshot(motionObserved: true)

    func testUnlocksAfterQuorum() {
        var e = engine()
        XCTAssertEqual(e.process(FrameEvidence(scores: [me: 0.7], liveness: live, timestamp: 0)), .pending(reason: "collecting"))
        _ = e.process(FrameEvidence(scores: [me: 0.4], liveness: live, timestamp: 0.1))
        _ = e.process(FrameEvidence(scores: [me: 0.65], liveness: live, timestamp: 0.2))
        guard case .unlock(let id, _) = e.process(FrameEvidence(scores: [me: 0.66], liveness: live, timestamp: 0.3)) else { return XCTFail() }
        XCTAssertEqual(id, me)
    }

    func testStrangerIsNoMatch() {
        var e = engine()
        var last: AuthDecision = .pending(reason: "")
        for i in 0..<5 { last = e.process(FrameEvidence(scores: [me: 0.2], liveness: live, timestamp: Double(i))) }
        guard case .noMatch = last else { return XCTFail("\(last)") }
    }

    func testAmbiguousTwoFacesNeverUnlock() {
        var e = engine()
        for i in 0..<10 {
            let d = e.process(FrameEvidence(scores: [me: 0.70, other: 0.68], liveness: live, timestamp: Double(i)))
            if case .unlock = d { XCTFail("unlocked on ambiguous scores") }
        }
    }

    func testFrozenIsSpoof() {
        var e = engine()
        let d = e.process(FrameEvidence(scores: [me: 0.9], liveness: LivenessSnapshot(frozenReplaySuspected: true), timestamp: 0))
        XCTAssertEqual(d, .spoofSuspected(reason: "frozen-frame"))
    }

    func testWaitsForBlinkThenTimesOut() {
        var e = engine { $0.requireBlink = true }
        for i in 0..<3 { _ = e.process(FrameEvidence(scores: [me: 0.8], liveness: live, timestamp: Double(i) * 0.1)) }
        XCTAssertEqual(e.process(FrameEvidence(scores: [me: 0.8], liveness: live, timestamp: 1)), .pending(reason: "waiting-blink"))
        var blinked = live; blinked.blinkObserved = true
        guard case .unlock = e.process(FrameEvidence(scores: [me: 0.8], liveness: blinked, timestamp: 1.2)) else { return XCTFail() }

        var e2 = engine { $0.requireBlink = true }
        for i in 0..<3 { _ = e2.process(FrameEvidence(scores: [me: 0.8], liveness: live, timestamp: Double(i) * 0.1)) }
        XCTAssertEqual(e2.process(FrameEvidence(scores: [me: 0.8], liveness: live, timestamp: 10)), .spoofSuspected(reason: "no-blink"))
    }

    func testPadRejection() {
        var e = engine()
        var last: AuthDecision = .pending(reason: "")
        for i in 0..<3 { last = e.process(FrameEvidence(scores: [me: 0.9], padLiveScore: 0.1, liveness: live, timestamp: Double(i))) }
        XCTAssertEqual(last, .spoofSuspected(reason: "pad-model"))
    }
}

final class PolicyTests: XCTestCase {
    func testManualLockRequiresAbsenceOrInput() {
        var g = UnlockGate(origin: .manual, delayEnabled: true)
        XCTAssertFalse(g.noteFrame(facePresent: true, at: 0))
        XCTAssertFalse(g.noteFrame(facePresent: false, at: 1))
        XCTAssertFalse(g.noteFrame(facePresent: true, at: 1.4)) // отсутствовал всего 0.4 с
        XCTAssertFalse(g.noteFrame(facePresent: false, at: 2))
        XCTAssertFalse(g.noteFrame(facePresent: false, at: 3.6))
        XCTAssertTrue(g.noteFrame(facePresent: true, at: 3.7))

        var g2 = UnlockGate(origin: .manual, delayEnabled: true)
        g2.noteUserInput()
        XCTAssertTrue(g2.isArmed)
        XCTAssertTrue(UnlockGate(origin: .wake, delayEnabled: true).isArmed)
        XCTAssertTrue(UnlockGate(origin: .manual, delayEnabled: false).isArmed)
    }

    func testLockoutAndReauth() {
        var s = FaceUnlockSettings(); s.maxFailedAttempts = 2
        var st = AgentState()
        let now = Date()
        UnlockPolicy.registerManualUnlock(&st, now: now)
        XCTAssertNil(UnlockPolicy.block(settings: s, state: st, hasTemplates: true, hasPassword: true, now: now))
        UnlockPolicy.registerFailure(&st, settings: s)
        UnlockPolicy.registerFailure(&st, settings: s)
        XCTAssertEqual(UnlockPolicy.block(settings: s, state: st, hasTemplates: true, hasPassword: true, now: now), .lockedOut)
        UnlockPolicy.registerManualUnlock(&st, now: now)
        s.reauthIntervalSeconds = 60
        XCTAssertNil(UnlockPolicy.block(settings: s, state: st, hasTemplates: true, hasPassword: true, now: now.addingTimeInterval(30)))
        XCTAssertEqual(UnlockPolicy.block(settings: s, state: st, hasTemplates: true, hasPassword: true, now: now.addingTimeInterval(61)), .reauthRequired)
        XCTAssertEqual(UnlockPolicy.block(settings: s, state: st, hasTemplates: false, hasPassword: true, now: now), .noTemplates)
    }

    func testSettingsDecodeWithDefaultsAndSanitize() throws {
        let s = try JSONDecoder().decode(FaceUnlockSettings.self, from: Data(#"{"matchThreshold": 0.1, "quorumFrames": 50}"#.utf8))
        XCTAssertEqual(s.matchThreshold, 0.30)
        XCTAssertEqual(s.quorumFrames, s.windowFrames)
        XCTAssertTrue(s.enabled)
    }
}

final class TemplateTests: XCTestCase {
    func testRoundTripAndWrongKey() throws {
        let db = TemplateDatabase(faces: [FaceTemplate(name: "Основное", modelIdentifier: "m", embeddings: [[1, 2, 3], [3, 2, 1]])])
        let key = SymmetricKey(size: .bits256)
        let sealed = try TemplateCrypto.seal(db, key: key)
        XCTAssertEqual(try TemplateCrypto.open(sealed, key: key), db)
        XCTAssertThrowsError(try TemplateCrypto.open(sealed, key: SymmetricKey(size: .bits256)))
        var tampered = sealed; tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try TemplateCrypto.open(tampered, key: key))
    }

    func testCuratorDropsOutliers() {
        let base: [Float] = (0..<32).map { Float($0 % 5) - 2 }
        var es = (0..<10).map { i in base.enumerated().map { $0.element + Float(($0.offset + i) % 3) * 0.1 } }
        var outlier = [Float](repeating: 0, count: 32)
        for j in 0..<32 {
            let sign: Float = j % 2 == 0 ? 1 : -1
            outlier[j] = Float((j * 7) % 11) * sign
        }
        es.append(outlier)
        let curated = EnrollmentCurator.curate(es)
        XCTAssertEqual(curated.count, 10)
    }

    func testKeystrokeChunks() {
        let chunks = KeystrokePlan.utf16Chunks(fromUTF8: Data("aй😀".utf8))!
        XCTAssertEqual(chunks.count, 3)
        XCTAssertEqual(chunks[2].count, 2)
        XCTAssertNil(KeystrokePlan.utf16Chunks(fromUTF8: Data("ab\n".utf8)))
    }
}

final class UnlockTimelineTests: XCTestCase {
    func testKeepsFirstOccurrenceAndCountsFrames() {
        var t = UnlockTimeline(startedAt: 100)
        t.mark(.firstFrame, at: 101.25)
        t.mark(.firstFrame, at: 105)
        t.noteFrame(kind: "pose", elapsedMs: 20)
        t.noteFrame(kind: "analyzed", elapsedMs: 80.4)
        t.noteFrame(kind: "analyzed", elapsedMs: 30)
        XCTAssertEqual(t.stages[.firstFrame], 1250)
        XCTAssertEqual(t.frames, ["pose": 1, "analyzed": 2])

        let f = t.fields(endedAt: 103)
        XCTAssertEqual(f["totalMs"] as? Int, 3000)
        XCTAssertEqual(f["firstFrameMs"] as? Int, 1250)
        XCTAssertEqual(f["firstGoodFrameTookMs"] as? Int, 80)
        XCTAssertEqual(f["slowestFrameMs"] as? Int, 80)
        XCTAssertNil(f["matchedMs"], "этапы, до которых не дошло, в журнал не попадают")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(f))
    }
}
