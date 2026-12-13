import Foundation
import HuggingFace
import Observation
import AppKit
import SwiftUI

@Observable
@MainActor
public class ModelManager {
    public var models: [ModelInfo] = []
    public var isDownloading = false
    public var isConnecting = false
    public var downloadingModelId: String? = nil
    public var currentHubPath: String = AppConfiguration.currentHubPath.path

    private let logger = AppLogger.service("ModelManager")
    private var hubClient: HubClient { AppConfiguration.hubClient }
    private var downloadTask: Task<Void, Never>?
    internal var downloadSnapshotProvider: ((Repo.ID, @escaping @Sendable (Progress) -> Void) async throws -> URL)? = nil

    public init() { Task { await fetchCollectionModels() } }

    public static func resolveSelectedModel(current: String, models: [ModelInfo]) -> String {
        let downloaded = models.filter(\.isDownloaded)
        if downloaded.isEmpty { return "" }
        if downloaded.count == 1 { return downloaded[0].id }
        return downloaded.contains(where: { $0.id == current }) ? current : ""
    }

    public func fetchCollectionModels() async {
        let specs = [("mlx-community/translategemma-4b-it-4bit", "2.2 GB"), ("mlx-community/translategemma-12b-it-4bit", "6.7 GB"), ("mlx-community/translategemma-27b-it-4bit", "15.2 GB")]
        let fetched = specs.map { id, size in ModelInfo(id: id, name: id.split(separator: "/").last.map(String.init) ?? id, size: size, isDownloaded: checkIfDownloaded(modelId: id)) }
        withAnimation(.easeInOut(duration: 0.2)) { self.models = fetched }
    }

    public func getModelDirectory(modelId: String) -> URL { AppConfiguration.getLocalModelPath(modelId: modelId) }
    public func checkIfDownloaded(modelId: String) -> Bool { AppConfiguration.isModelFullyDownloaded(modelId: modelId) }

    public func downloadModel(modelId: String) async {
        isDownloading = true; downloadingModelId = modelId
        downloadTask = Task {
            await MainActor.run { self.isConnecting = true }
            defer { Task { @MainActor in self.isDownloading = false; self.isConnecting = false; self.downloadingModelId = nil; self.downloadTask = nil } }
            guard let repoId = Repo.ID(rawValue: modelId) else { logger.error("Invalid Model ID: \(modelId)"); return }
            let downloader = downloadSnapshotProvider ?? { [hubClient] repo, p in try await hubClient.downloadSnapshot(of: repo, progressHandler: p) }
            let sniffer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                AppConfiguration.downloadSession.getAllTasks { tasks in
                    for t in tasks where t.countOfBytesReceived > 0 && (t.countOfBytesExpectedToReceive > 10_000_000 || t.countOfBytesExpectedToReceive == -1) {
                        let c = t.countOfBytesReceived, tot = t.countOfBytesExpectedToReceive
                        Task { @MainActor in self.updateProgress(modelId: modelId, completed: c, total: tot, fraction: tot > 0 ? Double(c) / Double(tot) : nil) }
                    }
                }
            }
            defer { sniffer.invalidate() }
            do {
                _ = try await downloader(repoId) { p in
                    let c = p.completedUnitCount, tot = p.totalUnitCount, f = p.fractionCompleted
                    Task { @MainActor in if c > 0 { self.isConnecting = false }; self.updateProgress(modelId: modelId, completed: c, total: tot, fraction: f) }
                }
                if !Task.isCancelled, let i = models.firstIndex(where: { $0.id == modelId }) { models[i].isDownloaded = true; models[i].downloadProgress = 1.0 }
            } catch { if !Task.isCancelled { logger.error("Download failed for \(modelId): \(error)") } }
        }
        await downloadTask?.value
    }

    private func updateProgress(modelId: String, completed: Int64, total: Int64, fraction: Double?) {
        guard let i = models.firstIndex(where: { $0.id == modelId }), completed > models[i].completedSize else { return }
        models[i].completedSize = completed; if total > 0 { models[i].totalSize = total }; if let f = fraction { models[i].downloadProgress = f }
    }

    public func cancelDownload() {
        downloadTask?.cancel(); downloadTask = nil; isDownloading = false; downloadingModelId = nil
        for i in models.indices where !models[i].isDownloaded { models[i].downloadProgress = 0 }
    }

    public func revealInFinder(modelId: String) {
        let p = AppConfiguration.getLocalModelPath(modelId: modelId)
        if FileManager.default.fileExists(atPath: p.path) { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: p.path) }
    }

    public func deleteModel(modelId: String) {
        let hub = AppConfiguration.currentHubPath, mid = AppConfiguration.getModernHubId(modelId: modelId)
        for p in [hub.appendingPathComponent(mid), hub.appendingPathComponent("models").appendingPathComponent(modelId), hub.appendingPathComponent(".locks").appendingPathComponent(mid)] {
            try? FileManager.default.removeItem(at: p)
        }
        if let i = models.firstIndex(where: { $0.id == modelId }) { models[i].isDownloaded = false; models[i].downloadProgress = 0 }
    }

    public func selectCustomHubPath() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { AppConfiguration.updateHubPath(url); currentHubPath = url.path; Task { await fetchCollectionModels() } }
    }

    public func resetToDefaultHubPath() {
        AppConfiguration.resetHubPath(); currentHubPath = AppConfiguration.currentHubPath.path; Task { await fetchCollectionModels() }
    }
}
