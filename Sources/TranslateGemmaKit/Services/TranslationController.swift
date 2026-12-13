import Foundation
import SwiftUI
import Observation
import MLX
import AppKit

@Observable
public class TranslationController {
    public var tasks: [TranslationTask] = []
    public var isBatchProcessing = false
    public var exportDirectory: URL? = nil

    private var taskURLs: Set<URL> = []
    private let srtParser = SRTParser()
    private let vttParser = VTTParser()
    private let mdParser = MarkdownParser()
    private static let supportedExtensions: Set<String> = ["srt", "vtt", "ass", "md", "markdown", "txt"]

    public init() {}
    public func revealInFinder(outputURL: URL) { NSWorkspace.shared.activateFileViewerSelecting([outputURL]) }

    public func addFiles(_ urls: [URL], sourceLang: String?, targetLang: String) {
        for url in urls {
            guard !url.lastPathComponent.hasPrefix("."), Self.supportedExtensions.contains(url.pathExtension.lowercased()), taskURLs.insert(url).inserted else { continue }
            var task = TranslationTask(sourceURL: url, targetLang: targetLang)
            task.sourceLang = sourceLang; task.translatableSize = estimateTranslatableSize(for: url)
            tasks.append(task)
        }
    }

    public func updatePendingTasksTargetLanguage(to lang: String) {
        for i in tasks.indices where tasks[i].status == .pending { tasks[i].targetLang = lang }
    }
    public func clearTasks() { tasks.removeAll(); taskURLs.removeAll() }
    public func removeTask(_ task: TranslationTask) { tasks.removeAll { $0.id == task.id }; taskURLs.remove(task.sourceURL) }
    public func removeTasks(ids: Set<UUID>) { tasks.removeAll { ids.contains($0.id) }; taskURLs = Set(tasks.map(\.sourceURL)) }
    public func updateTargetLanguageForTasks(ids: Set<UUID>, to lang: String) {
        for i in tasks.indices where ids.contains(tasks[i].id) && tasks[i].status == .pending { tasks[i].targetLang = lang }
    }

    private func estimateTranslatableSize(for url: URL) -> Int64 {
        guard let content = try? String(contentsOf: url) else { return 0 }
        switch url.pathExtension.lowercased() {
        case "srt": return Int64(srtParser.parse(content: content).reduce(0) { $0 + $1.text.count })
        case "vtt": return Int64(vttParser.parse(content: content).reduce(0) { $0 + $1.text.count })
        case "ass": return Int64(ASSParser().parse(content: content).reduce(0) { $0 + $1.text.count })
        case "md", "markdown": return Int64(mdParser.parseForTranslation(content: content).reduce(0) { if case .text(let t, _) = $1 { return $0 + t.count }; return $0 })
        default: return Int64(content.count)
        }
    }

    public func processFile(url: URL, sourceLang: String?, targetLang: String, onProgress: ((Int, Int) -> Void)? = nil, translator: (String) async throws -> String) async throws -> String {
        let content = try String(contentsOf: url)
        switch url.pathExtension.lowercased() {
        case "srt": return try await processSubtitle(content, srtParser, onProgress, translator)
        case "vtt": return try await processSubtitle(content, vttParser, onProgress, translator)
        case "ass": return try await processSubtitle(content, ASSParser(), onProgress, translator)
        case "md", "markdown":
            let chunks = mdParser.parseForTranslation(content: content)
            let total = chunks.reduce(0) { if case .text = $1 { return $0 + 1 }; return $0 }
            var translated: [String] = []; translated.reserveCapacity(total); var cur = 0
            for c in chunks {
                if case .text(let t, let phs) = c {
                    cur += 1; onProgress?(cur, total)
                    var out = try await translator(t)
                    for (ph, orig) in phs { out = out.replacingOccurrences(of: ph, with: orig) }
                    translated.append(out)
                }
            }
            return mdParser.assemble(chunks: chunks, translatedTexts: translated)
        default:
            onProgress?(0, 1); let res = try await translator(content); onProgress?(1, 1); return res
        }
    }

    private func processSubtitle(_ content: String, _ parser: SubtitleParser, _ onProgress: ((Int, Int) -> Void)?, _ translator: (String) async throws -> String) async throws -> String {
        var ps = parser.parse(content: content)
        for i in ps.indices {
            onProgress?(i + 1, ps.count)
            if !ps[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ps[i].text = try await translator(ps[i].text) }
        }
        return parser.write(paragraphs: ps)
    }

    @MainActor
    public func runBatch(translationService: TranslationService, selectedModelId: String) async {
        isBatchProcessing = true; defer { isBatchProcessing = false }
        translationService.startBatchSession(estimatedTokens: 0); defer { translationService.endBatchSession() }
        for i in tasks.indices where tasks[i].status == .pending {
            if tasks[i].isCancelled { tasks[i].status = .failed("Cancelled"); continue }
            if Task.isCancelled { break }
            let url = tasks[i].sourceURL, src = tasks[i].sourceLang, dst = tasks[i].targetLang
            let outURL = generateOutputURL(for: url, targetLang: dst), t0 = Date()
            tasks[i].status = .processing
            do {
                let folder = exportDirectory ?? url.deletingLastPathComponent()
                guard FileManager.default.isWritableFile(atPath: folder.path) else {
                    throw NSError(domain: "TranslationController", code: 1, userInfo: [NSLocalizedDescriptionKey: "No write permission in directory: \(folder.lastPathComponent)"])
                }
                try await translationService.loadModel(modelId: selectedModelId)
                let res = try await processFile(url: url, sourceLang: src, targetLang: dst) { text in
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
                    if self.tasks[i].isCancelled { throw CancellationError() }
                    return try await translationService.translate(text: text, sourceLang: src, targetLang: dst) { _ in if self.tasks[i].isCancelled { throw CancellationError() } }
                }
                try res.write(to: outURL, atomically: true, encoding: .utf8)
                tasks[i].duration = Date().timeIntervalSince(t0); tasks[i].status = .completed(outputURL: outURL)
                MLX.Memory.clearCache()
            } catch is CancellationError {
                tasks[i].duration = Date().timeIntervalSince(t0); tasks[i].status = .failed("Cancelled")
                if Task.isCancelled { break }
            } catch {
                tasks[i].duration = Date().timeIntervalSince(t0); tasks[i].status = .failed(error.localizedDescription)
            }
        }
    }

    internal func generateOutputURL(for url: URL, targetLang: String) -> URL {
        let code = LanguageManager.getShortCode(for: targetLang), name = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        let base = exportDirectory ?? url.deletingLastPathComponent()
        var out = base.appendingPathComponent("\(name).\(code).\(ext)"), idx = 1
        while FileManager.default.fileExists(atPath: out.path) { out = base.appendingPathComponent("\(name).\(code).\(idx).\(ext)"); idx += 1 }
        return out
    }
}

public struct TranslationTask: Identifiable, Equatable {
    public let id = UUID()
    public let sourceURL: URL
    public var status: TaskStatus = .pending
    public var sourceLang: String? = nil
    public var targetLang: String
    public var isCancelled = false
    public var duration: TimeInterval? = nil
    public let fileSize: Int64
    public var translatableSize: Int64
    public var fileName: String { sourceURL.lastPathComponent }

    public init(sourceURL: URL, targetLang: String) {
        self.sourceURL = sourceURL; self.targetLang = targetLang
        let size = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0
        self.fileSize = size; self.translatableSize = size
    }
}

public enum TaskStatus: Equatable {
    case pending, processing, completed(outputURL: URL), failed(String)
    public var description: String {
        switch self { case .pending: return "Pending"; case .processing: return "Processing"; case .completed: return "Completed"; case .failed(let e): return "Failed: \(e)" }
    }
}
