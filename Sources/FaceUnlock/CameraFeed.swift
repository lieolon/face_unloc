import AVFoundation
import CoreMedia
import Foundation
import QuartzCore

/// Захват видео со встроенной камеры. Кадры отдаются в `onFrame` на фоновой очереди;
/// пока обработчик занят, новые кадры отбрасываются (без накопления задержки).
final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum CameraError: Error, CustomStringConvertible {
        case notAuthorized
        case noSuitableCamera
        case configurationFailed(String)
        var description: String {
            switch self {
            case .notAuthorized: return L("нет доступа к камере", "no camera access")
            case .noSuitableCamera: return L("не найдена подходящая камера (для USB/iPhone включите «Разрешить внешние камеры»)", "no suitable camera found (for USB/iPhone turn on “Allow external cameras”)")
            case .configurationFailed(let s): return L("ошибка камеры: \(s)", "camera error: \(s)")
            }
        }
    }

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.lielon.FaceUnlock.camera.session")
    private let frameQueue = DispatchQueue(label: "com.lielon.FaceUnlock.camera.frames", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var lastDelivered: CFTimeInterval = 0
    private var configured = false

    /// Максимальная частота обработки кадров.
    var maxFPS: Double = 12
    var onFrame: ((CVPixelBuffer, CFTimeInterval) -> Void)?
    private(set) var deviceName: String?

    /// Выбор камеры, по убыванию доверия:
    ///  1. встроенная камера Mac (Apple, не Continuity);
    ///  2. камера Apple Studio Display / Pro Display (внешняя, производитель Apple, не Continuity) — разрешена всегда;
    ///  3. только при `allowExternal`: любая USB-камера, затем iPhone через Continuity Camera.
    /// Виртуальные камеры (OBS и т.п.) тоже выглядят как «внешние», поэтому п.3 выключен по умолчанию.
    static func selectDevice(allowExternal: Bool) -> AVCaptureDevice? {
        let all = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices
        let isApple: (AVCaptureDevice) -> Bool = { $0.manufacturer.localizedCaseInsensitiveContains("Apple") }
        if let d = all.first(where: { $0.deviceType == .builtInWideAngleCamera && !$0.isContinuityCamera && isApple($0) }) { return d }
        if let d = all.first(where: { $0.deviceType == .external && !$0.isContinuityCamera && isApple($0) }) { return d }
        guard allowExternal else { return nil }
        return all.first(where: { $0.deviceType == .external && !$0.isContinuityCamera })
            ?? all.first(where: { $0.isContinuityCamera })
    }

    /// Все видимые камеры — для подсказок в интерфейсе.
    static func availableDeviceNames() -> [String] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified)
            .devices.map(\.localizedName)
    }

    static var authorization: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    func start(allowExternal: Bool, completion: @escaping (Error?) -> Void) {
        sessionQueue.async { [self] in
            guard Self.authorization == .authorized else { return completion(CameraError.notAuthorized) }
            if !configured {
                guard let device = Self.selectDevice(allowExternal: allowExternal) else {
                    return completion(CameraError.noSuitableCamera)
                }
                do {
                    session.beginConfiguration()
                    session.sessionPreset = .vga640x480
                    if !session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .high }
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw CameraError.configurationFailed("input") }
                    session.addInput(input)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    output.setSampleBufferDelegate(self, queue: frameQueue)
                    guard session.canAddOutput(output) else { throw CameraError.configurationFailed("output") }
                    session.addOutput(output)
                    session.commitConfiguration()
                    deviceName = device.localizedName
                    configured = true
                } catch {
                    session.commitConfiguration()
                    return completion(error)
                }
            }
            if !session.isRunning { session.startRunning() }
            completion(nil)
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    var isRunning: Bool { session.isRunning }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CACurrentMediaTime()
        lock.lock()
        if busy || now - lastDelivered < 1.0 / maxFPS {
            lock.unlock()
            return
        }
        busy = true
        lastDelivered = now
        lock.unlock()
        onFrame?(pb, now)
        lock.lock(); busy = false; lock.unlock()
    }
}
