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
            case .notAuthorized: return "нет доступа к камере"
            case .noSuitableCamera: return "не найдена встроенная камера"
            case .configurationFailed(let s): return "ошибка камеры: \(s)"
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

    /// Выбор камеры: по умолчанию только встроенная камера Apple (не Continuity, не виртуальная, не USB).
    static func selectDevice(allowExternal: Bool) -> AVCaptureDevice? {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if allowExternal { types.append(.external) }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        let builtIn = devices.filter { d in
            d.deviceType == .builtInWideAngleCamera && !d.isContinuityCamera && d.manufacturer.localizedCaseInsensitiveContains("Apple")
        }
        if let d = builtIn.first { return d }
        return allowExternal ? devices.first { !$0.isContinuityCamera } : nil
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
