import CoreML
import CoreVideo
import FaceUnlockCore
import Foundation

/// Обёртка над CoreML-моделью с автоопределением входа.
/// Поддерживаются:
///  - вход-изображение (BGRA/RGB или Gray) любого размера — предобработка «зашита» в модель;
///  - вход-тензор [1,3,H,W], [1,H,W,3], [1,1,H,W], [3,H,W] — нормировка (x − 127.5) / 127.5, порядок RGB.
final class CoreMLImageModel {
    enum ModelError: Error, CustomStringConvertible {
        case notFound(String)
        case unsupportedInput(String)
        case noOutput
        var description: String {
            switch self {
            case .notFound(let s): return L("модель не найдена: \(s)", "model not found: \(s)")
            case .unsupportedInput(let s): return L("неподдерживаемый вход модели: \(s)", "unsupported model input: \(s)")
            case .noOutput: return L("модель не вернула тензор", "model returned no tensor")
            }
        }
    }

    private enum InputKind {
        case image(width: Int, height: Int, constraint: MLImageConstraint)
        case tensor(shape: [Int], channelsFirst: Bool, channels: Int, width: Int, height: Int, dataType: MLMultiArrayDataType)
    }

    let model: MLModel
    let identifier: String
    private let inputName: String
    private let input: InputKind
    private let lock = NSLock()

    var inputWidth: Int {
        switch input {
        case .image(let w, _, _): return w
        case .tensor(_, _, _, let w, _, _): return w
        }
    }

    /// Ищет модель в `Models/` каталога поддержки: сначала скомпилированную `.mlmodelc`,
    /// иначе компилирует `.mlpackage`/`.mlmodel` и кэширует результат рядом; если там пусто —
    /// берёт модель из ресурсов приложения.
    static func locate(baseName: String) throws -> URL {
        let dir = FaceUnlockPaths.modelsDirectory
        let fm = FileManager.default
        let compiled = dir.appendingPathComponent("\(baseName).mlmodelc")
        let sources = ["mlpackage", "mlmodel"].map { dir.appendingPathComponent("\(baseName).\($0)") }
        if let src = sources.first(where: { fm.fileExists(atPath: $0.path) }) {
            let srcDate = (try? fm.attributesOfItem(atPath: src.path)[.modificationDate] as? Date) ?? .distantPast
            let compiledDate = (try? fm.attributesOfItem(atPath: compiled.path)[.modificationDate] as? Date) ?? .distantPast
            if !fm.fileExists(atPath: compiled.path) || srcDate > compiledDate {
                let tmp = try MLModel.compileModel(at: src)
                try? fm.removeItem(at: compiled)
                try fm.moveItem(at: tmp, to: compiled)
            }
        }
        if fm.fileExists(atPath: compiled.path) { return compiled }
        // Модель, вложенная в приложение при сборке (scripts/build_app.sh --with-model).
        // Пользовательская модель в Models/ имеет приоритет.
        if let bundled = Bundle.main.url(forResource: baseName, withExtension: "mlmodelc") { return bundled }
        throw ModelError.notFound(compiled.path)
    }

    init(url: URL) throws {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: cfg)
        let desc = model.modelDescription
        let author = desc.metadata[.author] as? String ?? ""
        let version = desc.metadata[.versionString] as? String ?? ""
        identifier = [url.deletingPathExtension().lastPathComponent, version, author.isEmpty ? nil : String(author.prefix(40))]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "|")

        guard let (name, d) = desc.inputDescriptionsByName.first(where: { $0.value.type == .image || $0.value.type == .multiArray }) else {
            throw ModelError.unsupportedInput(L("нет входа image/multiArray", "no image/multiArray input"))
        }
        inputName = name
        if d.type == .image, let c = d.imageConstraint {
            input = .image(width: c.pixelsWide, height: c.pixelsHigh, constraint: c)
        } else if let c = d.multiArrayConstraint {
            let shape = c.shape.map(\.intValue)
            let dims = shape.count == 4 ? Array(shape.dropFirst()) : shape
            guard dims.count == 3 else { throw ModelError.unsupportedInput("shape \(shape)") }
            if dims[0] == 3 || dims[0] == 1 {
                input = .tensor(shape: shape, channelsFirst: true, channels: dims[0], width: dims[2], height: dims[1], dataType: c.dataType)
            } else if dims[2] == 3 || dims[2] == 1 {
                input = .tensor(shape: shape, channelsFirst: false, channels: dims[2], width: dims[1], height: dims[0], dataType: c.dataType)
            } else {
                throw ModelError.unsupportedInput("shape \(shape)")
            }
        } else {
            throw ModelError.unsupportedInput(name)
        }
    }

    /// Прогон модели. Возвращает все выходные тензоры в виде [Float].
    func run(_ face: AlignedFace) throws -> [String: [Float]] {
        let value: MLFeatureValue
        switch input {
        case .image(_, _, let constraint):
            value = try MLFeatureValue(cgImage: face.image, constraint: constraint, options: nil)
        case .tensor(let shape, let channelsFirst, let channels, let w, let h, let dataType):
            value = MLFeatureValue(multiArray: try makeTensor(face, shape: shape, channelsFirst: channelsFirst, channels: channels, width: w, height: h, dataType: dataType))
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: value])
        lock.lock(); defer { lock.unlock() }
        let out = try model.prediction(from: provider)
        var result: [String: [Float]] = [:]
        for name in out.featureNames {
            guard let arr = out.featureValue(for: name)?.multiArrayValue else { continue }
            result[name] = Self.floats(arr)
        }
        guard !result.isEmpty else { throw ModelError.noOutput }
        return result
    }

    private func makeTensor(_ face: AlignedFace, shape: [Int], channelsFirst: Bool, channels: Int, width: Int, height: Int, dataType: MLMultiArrayDataType) throws -> MLMultiArray {
        // Масштабируем кроп к размеру входа (обычно 112 = кроп, тогда без изменений).
        let src = face.width == width && face.height == height ? face.rgba : Self.resample(face, width: width, height: height)
        let arr = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: dataType == .float16 ? .float16 : .float32)
        let plane = width * height
        func value(_ p: Int, _ c: Int) -> Float {
            if channels == 1 {
                let r = Float(src[p * 4]), g = Float(src[p * 4 + 1]), b = Float(src[p * 4 + 2])
                return ((0.299 * r + 0.587 * g + 0.114 * b) - 127.5) / 127.5
            }
            return (Float(src[p * 4 + c]) - 127.5) / 127.5
        }
        func index(_ p: Int, _ c: Int) -> Int { channelsFirst ? c * plane + p : p * channels + c }
        if arr.dataType == .float16 {
            #if arch(arm64)
            let ptr = arr.dataPointer.bindMemory(to: Float16.self, capacity: plane * channels)
            for p in 0..<plane { for c in 0..<channels { ptr[index(p, c)] = Float16(value(p, c)) } }
            #else
            // На Intel нет Float16 в Swift — медленнее, через NSNumber.
            for p in 0..<plane { for c in 0..<channels { arr[index(p, c)] = NSNumber(value: value(p, c)) } }
            #endif
        } else {
            let ptr = arr.dataPointer.bindMemory(to: Float.self, capacity: plane * channels)
            for p in 0..<plane { for c in 0..<channels { ptr[index(p, c)] = value(p, c) } }
        }
        return arr
    }

    private static func resample(_ face: AlignedFace, width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        out.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(face.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return out
    }

    static func floats(_ arr: MLMultiArray) -> [Float] {
        let n = arr.count
        var out = [Float](repeating: 0, count: n)
        // Учитываем возможные «непрерывные» и strided-массивы через subscript для нестандартных типов.
        switch arr.dataType {
        case .float32 where Self.isContiguous(arr):
            let p = arr.dataPointer.bindMemory(to: Float.self, capacity: n)
            for i in 0..<n { out[i] = p[i] }
        #if arch(arm64)
        case .float16 where Self.isContiguous(arr):
            let p = arr.dataPointer.bindMemory(to: Float16.self, capacity: n)
            for i in 0..<n { out[i] = Float(p[i]) }
        #endif
        case .double where Self.isContiguous(arr):
            let p = arr.dataPointer.bindMemory(to: Double.self, capacity: n)
            for i in 0..<n { out[i] = Float(p[i]) }
        default:
            for i in 0..<n { out[i] = arr[i].floatValue }
        }
        return out
    }

    private static func isContiguous(_ arr: MLMultiArray) -> Bool {
        var expected = 1
        for (dim, stride) in zip(arr.shape.reversed(), arr.strides.reversed()) {
            if stride.intValue != expected { return false }
            expected *= dim.intValue
        }
        return true
    }
}

/// Модель-эмбеддер: лицо → L2-нормированный вектор признаков.
final class FaceEmbedder {
    static let baseName = "FaceEmbedder"
    let core: CoreMLImageModel
    var identifier: String { core.identifier }

    /// Модель взята из ресурсов приложения, а не из папки пользователя.
    let isBundled: Bool

    init() throws {
        let url = try CoreMLImageModel.locate(baseName: Self.baseName)
        isBundled = url.path.hasPrefix(Bundle.main.bundlePath)
        core = try CoreMLImageModel(url: url)
    }

    func embed(_ face: AlignedFace) throws -> [Float] {
        let outputs = try core.run(face)
        // Берём самый длинный выход (эмбеддинг 128…1024), игнорируя служебные (confidence и т.п.).
        guard let best = outputs.values.max(by: { $0.count < $1.count }), best.count >= 64 else {
            throw CoreMLImageModel.ModelError.noOutput
        }
        return VectorMath.l2Normalized(best)
    }
}

/// Необязательная PAD-модель (anti-spoofing): возвращает вероятность «живое лицо».
final class AntiSpoofModel {
    static let baseName = "AntiSpoof"
    let core: CoreMLImageModel
    let liveClassIndex: Int

    init?(liveClassIndex: Int) {
        guard let url = try? CoreMLImageModel.locate(baseName: Self.baseName),
              let core = try? CoreMLImageModel(url: url) else { return nil }
        self.core = core
        self.liveClassIndex = liveClassIndex
    }

    func liveScore(_ face: AlignedFace) -> Float? {
        guard let outputs = try? core.run(face), let v = outputs.values.min(by: { $0.count < $1.count }), !v.isEmpty else { return nil }
        if v.count == 1 {
            // Один выход: считаем, что это логит/вероятность «живого». Логит переводим сигмоидой.
            let x = v[0]
            return (0...1).contains(x) ? x : 1 / (1 + exp(-x))
        }
        guard liveClassIndex < v.count else { return nil }
        // Вектор классов: softmax (если это уже вероятности — softmax их почти не исказит по порядку,
        // но порог надо подбирать в окне «Тест распознавания»).
        let isProb = v.allSatisfy { (0...1).contains($0) } && abs(v.reduce(0, +) - 1) < 0.01
        if isProb { return v[liveClassIndex] }
        let m = v.max() ?? 0
        let ex = v.map { exp($0 - m) }
        return ex[liveClassIndex] / ex.reduce(0, +)
    }
}
