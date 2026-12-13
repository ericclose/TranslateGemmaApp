import Foundation
import AppKit
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import HuggingFace
import Observation
import os

private struct AppHubDownloader: MLXLMCommon.Downloader {
    let client: HuggingFace.HubClient
    func download(id: String, revision: String?, matching patterns: [String], useLatest: Bool, progressHandler: @Sendable @escaping (Progress) -> Void) async throws -> URL {
        guard let repo = HuggingFace.Repo.ID(rawValue: id) else {
            throw NSError(domain: "TranslationService", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid repository ID: \(id)"])
        }
        return try await client.downloadSnapshot(of: repo, revision: revision ?? "main", matching: patterns, progressHandler: progressHandler)
    }
}

private struct AppTokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer
    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }
    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
        do { return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext) }
        catch Tokenizers.TokenizerError.missingChatTemplate { throw MLXLMCommon.TokenizerError.missingChatTemplate }
    }
}

private struct AppTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        AppTokenizerBridge(upstream: try await Tokenizers.AutoTokenizer.from(modelFolder: directory))
    }
}

@Observable
@MainActor
public class TranslationService {
    public var isTranslating = false
    public var progress: Double = 0
    public var totalTimeTaken: TimeInterval? = nil

    private var globalStartTime: Date?
    private var isBatchSessionActive = false
    private var modelContainer: ModelContainer?
    private var currentModelId: String?
    private var lastActivityTime = Date()
    private var autoUnloadTimer: Timer?
    private var isBackgrounded = false
    private static let stopSequences = ["<end_of_turn>", "<eos>", "<|endoftext|>", "</s>"]

    public init() {
        autoUnloadTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkAutoUnload() } }
        #if os(macOS)
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.setBackgrounded(true) } }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.setBackgrounded(false); self?.recordActivity() } }
        #endif
    }

    public func recordActivity() { lastActivityTime = Date() }
    public func setBackgrounded(_ backgrounded: Bool) { isBackgrounded = backgrounded; if backgrounded { checkAutoUnload() } }
    private func checkAutoUnload() { guard modelContainer != nil, !isTranslating else { return }; if Date().timeIntervalSince(lastActivityTime) >= 600 || isBackgrounded { unloadModel() } }
    public func unloadModel() { modelContainer = nil; currentModelId = nil; MLX.Memory.clearCache() }
    private func setMemoryLimit(_ ratio: Double) { MLX.Memory.cacheLimit = Int(Double(ProcessInfo.processInfo.physicalMemory) * ratio) }

    public func loadModel(modelId: String) async throws {
        isTranslating = true; defer { isTranslating = false }; setMemoryLimit(0.5)
        if currentModelId == modelId && modelContainer != nil { return }
        let cfg = ModelConfiguration(id: modelId)
        let hubClient = AppConfiguration.hubClient
        modelContainer = try await Task.detached(priority: .high) {
            try await loadModelContainer(from: AppHubDownloader(client: hubClient), using: AppTokenizerLoader(), configuration: cfg)
        }.value
        currentModelId = modelId
    }

    public func prewarm() async throws {
        guard let container = modelContainer else { return }
        let msgs: [[String: Sendable]] = [["role": "user", "content": [["type": "text", "source_lang_code": "en", "target_lang_code": "zh", "text": "hi"] as [String: Sendable]]]]
        let params = GenerateParameters(maxTokens: 1, prefill: .init(stepSize: 256))
        _ = try await Task.detached(priority: .background) {
            try await container.generate(input: try await container.prepare(input: UserInput(messages: msgs as [[String: Any]])), parameters: params)
        }.value
    }

    public func translate(text: String, sourceLang: String?, targetLang: String, onChunk: ((String) throws -> Void)? = nil) async throws -> String {
        recordActivity(); isTranslating = true
        if !isBatchSessionActive { totalTimeTaken = nil; globalStartTime = Date() }
        setMemoryLimit(0.95)
        defer {
            if !isBatchSessionActive {
                isTranslating = false
                if let start = globalStartTime { totalTimeTaken = Date().timeIntervalSince(start) }
                setMemoryLimit(0.5); MLX.Memory.clearCache()
            }
        }
        guard let container = modelContainer else { throw NSError(domain: "TranslationService", code: 1, userInfo: [NSLocalizedDescriptionKey: "Model not loaded"]) }
        var fullOutput = ""
        for chunk in TextSplitter.split(text: text, maxChunkLength: 1500) {
            try Task.checkCancellation()
            let chunkOut = try await translateChunk(text: chunk.text, sourceLang: sourceLang, targetLang: targetLang, container: container, onChunk: onChunk)
            fullOutput += chunkOut + chunk.separator
            if !chunk.separator.isEmpty { try onChunk?(chunk.separator) }
        }
        return fullOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func startBatchSession(estimatedTokens: Int) { isBatchSessionActive = true; totalTimeTaken = nil; globalStartTime = Date(); isTranslating = true }
    public func endBatchSession() {
        isBatchSessionActive = false; isTranslating = false
        if let start = globalStartTime { totalTimeTaken = Date().timeIntervalSince(start) }
        setMemoryLimit(0.5); MLX.Memory.clearCache()
    }

    private func translateChunk(text: String, sourceLang: String?, targetLang: String, container: ModelContainer, onChunk: ((String) throws -> Void)?) async throws -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        let sCode = (sourceLang != nil && sourceLang != "Auto") ? LanguageManager.getCode(for: sourceLang!) : LanguageManager.detectLanguageCode(for: text)
        let msgs: [[String: Sendable]] = [["role": "user", "content": [["type": "text", "source_lang_code": sCode, "target_lang_code": LanguageManager.getCode(for: targetLang), "text": text] as [String: Sendable]]]]
        let prefill = currentModelId?.contains("27b") == true ? 64 : (currentModelId?.contains("12b") == true ? 128 : 256)
        let params = GenerateParameters(maxTokens: 2048, repetitionPenalty: nil, prefill: .init(stepSize: prefill))
        let stream = try await Task.detached(priority: .userInitiated) {
            try await container.generate(input: try await container.prepare(input: UserInput(messages: msgs as [[String: Any]])), parameters: params)
        }.value
        var out = ""
        for try await gen in stream {
            try Task.checkCancellation()
            if case .chunk(let genText) = gen {
                if Self.stopSequences.contains(where: { genText.contains($0) }) { break }
                out += genText; try onChunk?(genText); if out.count > 20000 { break }
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
