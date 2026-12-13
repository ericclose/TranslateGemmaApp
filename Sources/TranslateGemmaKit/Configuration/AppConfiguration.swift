import Foundation
import HuggingFace
import os

public enum AppConfiguration {
    public static let subsystem = "com.innovation.TranslateGemmaApp"
    private static let hubPathKey = "com.innovation.TranslateGemmaApp.customHubPath"

    public static var currentHubPath: URL {
        UserDefaults.standard.string(forKey: hubPathKey).map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub")
    }
    public static let downloadSession = URLSession(configuration: .default)
    public static private(set) var hubClient: HubClient = createHubClient()
    private static func createHubClient() -> HubClient {
        let p = currentHubPath; try? FileManager.default.createDirectory(at: p, withIntermediateDirectories: true)
        return HubClient(session: downloadSession, cache: HubCache(cacheDirectory: p))
    }
    public static func updateHubPath(_ newPath: URL) {
        UserDefaults.standard.set(newPath.path, forKey: hubPathKey)
        hubClient = HubClient(session: downloadSession, cache: HubCache(cacheDirectory: newPath))
    }
    public static func resetHubPath() { UserDefaults.standard.removeObject(forKey: hubPathKey); hubClient = createHubClient() }
    public static func getModernHubId(modelId: String) -> String { "models--" + modelId.replacingOccurrences(of: "/", with: "--") }

    public static func isModelFullyDownloaded(modelId: String) -> Bool {
        let path = getLocalModelPath(modelId: modelId)
        let fm = FileManager.default
        let exists = { (f: String) in fm.fileExists(atPath: path.appendingPathComponent(f).path) }
        guard exists("config.json"),
              ["tokenizer.json", "vocab.json", "tokenizer.model"].contains(where: exists) else { return false }
        return ["model.safetensors", "model.safetensors.index.json", "pytorch_model.bin", "pytorch_model.bin.index.json", "model.onnx"].contains(where: exists)
    }

    public static func getLocalModelPath(modelId: String) -> URL {
        let hub = currentHubPath
        let fm = FileManager.default
        let modernId = getModernHubId(modelId: modelId)
        let snapshotsPath = hub.appendingPathComponent(modernId).appendingPathComponent("snapshots")
        if fm.fileExists(atPath: snapshotsPath.path),
           let latest = (try? fm.contentsOfDirectory(atPath: snapshotsPath.path))?.sorted().last {
            return snapshotsPath.appendingPathComponent(latest)
        }
        let legacy = hub.appendingPathComponent("models").appendingPathComponent(modelId)
        return fm.fileExists(atPath: legacy.path) ? legacy : hub.appendingPathComponent(modernId)
    }
}

public enum AppLogger {
    public static func service(_ category: String) -> Logger {
        Logger(subsystem: AppConfiguration.subsystem, category: category)
    }
}
