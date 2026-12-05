import FaceUnlockCore
import Foundation
import os

/// Журнал: os.Logger (Console.app, subsystem com.lielon.FaceUnlock) + events.jsonl.
/// Никогда не пишет пароли, изображения, эмбеддинги.
enum Log {
    static let logger = Logger(subsystem: "com.lielon.FaceUnlock", category: "agent")
    private static let queue = DispatchQueue(label: "com.lielon.FaceUnlock.log")
    private static let maxLogBytes = 2_000_000

    static func info(_ msg: String) { logger.info("\(msg, privacy: .public)") }
    static func error(_ msg: String) { logger.error("\(msg, privacy: .public)") }

    /// Структурированное событие в events.jsonl.
    static func event(_ name: String, _ fields: [String: Any] = [:]) {
        var obj = fields
        obj["event"] = name
        obj["ts"] = ISO8601DateFormatter().string(from: Date())
        logger.info("event \(name, privacy: .public) \(String(describing: fields), privacy: .public)")
        queue.async {
            guard JSONSerialization.isValidJSONObject(obj),
                  var data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
            data.append(0x0A)
            let url = FaceUnlockPaths.eventsLog
            try? FaceUnlockPaths.ensureSupportDirectory()
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: url.path), let size = attrs[.size] as? Int, size > maxLogBytes {
                let old = url.deletingPathExtension().appendingPathExtension("1.jsonl")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            if let h = try? FileHandle(forWritingTo: url) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
                try? h.close()
            }
        }
    }
}
