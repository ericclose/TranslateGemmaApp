import XCTest
import Foundation
@testable import TranslateGemmaKit

/// Deterministic SplitMix64 PRNG for reproducible property-based testing.
private struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64 = 0x5EED_CAFE_BABE_1234) { self.state = seed }
    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }
    mutating func bool() -> Bool { (nextUInt64() & 1) == 1 }
    mutating func pick<T>(_ array: [T]) -> T { array[int(in: 0...(array.count - 1))] }
    mutating func word(minLen: Int = 1, maxLen: Int = 12) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<int(in: minLen...maxLen)).map { _ in pick(chars) })
    }
}

/// Property-based tests turning every bug fixed in git history into an executable invariant.
final class BugRegressionPropertyTests: XCTestCase {

    private func reconstruct(_ chunks: [MarkdownChunk], with parser: MarkdownParser) -> String {
        let restored = chunks.compactMap { chunk -> String? in
            guard case .text(let t, let phs) = chunk else { return nil }
            var s = t
            for (k, v) in phs { s = s.replacingOccurrences(of: k, with: v) }
            return s
        }
        return parser.assemble(chunks: chunks, translatedTexts: restored)
    }

    // MARK: - Commit 160d0a8: Thematic break regex & list/heading/blockquote prefix index computation
    func testProperty_160d0a8_ThematicBreakAndIndentedBlockPrefixes() {
        var rng = SeededRNG(seed: 0x160D0A8)
        let parser = MarkdownParser()
        let markers = ["#", "##", "###", ">", "-", "*", "+", "1.", "42.", "999."]
        let tbChars = ["-", "*", "_"]

        for _ in 0..<250 {
            let indent = String(repeating: rng.bool() ? " " : "\t", count: rng.int(in: 0...6))
            let line: String
            if rng.bool() {
                // Thematic break candidate, optionally with trailing non-whitespace text
                let ch = rng.pick(tbChars)
                let count = rng.int(in: 3...7)
                let sep = rng.bool() ? " " : ""
                let tb = (0..<count).map { _ in ch }.joined(separator: sep)
                let hasTrailingWord = rng.bool()
                line = indent + tb + (hasTrailingWord ? " \(rng.word())" : String(repeating: " ", count: rng.int(in: 0...3)))
                let chunks = parser.parseForTranslation(content: line)
                XCTAssertEqual(reconstruct(chunks, with: parser), line, "Lossless round-trip failed for: \(line.debugDescription)")
                let isIndentedCode = indent.hasPrefix("    ") || indent.hasPrefix("\t")
                if hasTrailingWord && !isIndentedCode {
                    let hasText = chunks.contains { if case .text = $0 { return true }; return false }
                    XCTAssertTrue(hasText, "Line with trailing text after \(tb) must NOT be treated as pure thematic break: \(line)")
                }
            } else {
                // Block prefix with arbitrary leading indentation and repeated marker tokens in body
                let m = rng.pick(markers)
                let spaces = String(repeating: " ", count: rng.int(in: 1...3))
                let body = "\(rng.word()) \(m) \(rng.word())"
                line = indent + m + spaces + body
                let chunks = parser.parseForTranslation(content: line)
                XCTAssertEqual(reconstruct(chunks, with: parser), line, "Indented prefix round-trip failed for: \(line.debugDescription)")
            }
        }
    }

    // MARK: - Commit ab8f88d: Markdown XML placeholder context preservation
    func testProperty_ab8f88d_InlineXMLPlaceholdersPreserveContext() {
        var rng = SeededRNG(seed: 0xAB8F88D)
        let parser = MarkdownParser()

        for _ in 0..<250 {
            let partsCount = rng.int(in: 1...5)
            var segments: [String] = []
            for _ in 0..<partsCount {
                segments.append(rng.word(minLen: 2, maxLen: 10))
                switch rng.int(in: 0...3) {
                case 0: segments.append("`\(rng.word())`")
                case 1: segments.append("[\(rng.word())](https://example.com/\(rng.word()))")
                case 2: segments.append("![\(rng.word())](img/\(rng.word()).png)")
                default: segments.append("<\(rng.word(minLen: 1, maxLen: 5))>")
                }
            }
            segments.append(rng.word())
            let line = segments.joined(separator: " ")
            let chunks = parser.parseForTranslation(content: line)

            let textChunks = chunks.compactMap { chunk -> (String, [String: String])? in
                if case .text(let t, let phs) = chunk { return (t, phs) }
                return nil
            }
            XCTAssertEqual(textChunks.count, 1, "Single paragraph line must not fragment into multiple .text chunks: \(line)")
            if let (body, phs) = textChunks.first {
                XCTAssertEqual(phs.count, partsCount)
                for ph in phs.keys { XCTAssertTrue(body.contains(ph), "Missing placeholder \(ph) in \(body)") }
            }
            XCTAssertEqual(reconstruct(chunks, with: parser), line)
        }
    }

    // MARK: - Commits 0cdfd69 & f5f12d2: SRT robust parsing, arrows, CRLF, and metadata round-trip
    func testProperty_0cdfd69_SRTRobustRoundTrip() {
        var rng = SeededRNG(seed: 0x0CDFD69)
        let parser = SRTParser()
        let arrows = ["-->", "->", "==>"]

        for _ in 0..<150 {
            let count = rng.int(in: 1...8)
            let nl = rng.bool() ? "\r\n" : "\n"
            var raw = ""
            var expected: [(Int, String, String, String, String?)] = []

            for i in 1...count {
                let sep = rng.bool() ? "," : "."
                let st = String(format: "%02d:%02d:%02d%@%03d", rng.int(in: 0...2), rng.int(in: 0...59), rng.int(in: 0...59), sep, rng.int(in: 0...999))
                let et = String(format: "%02d:%02d:%02d%@%03d", rng.int(in: 0...2), rng.int(in: 0...59), rng.int(in: 0...59), sep, rng.int(in: 0...999))
                let meta: String? = rng.bool() ? "X1:\(rng.int(in: 0...500)) Y1:\(rng.int(in: 0...500))" : nil
                let lines = (0..<rng.int(in: 1...3)).map { _ in "\(rng.word()) \(rng.word())" }
                let text = lines.joined(separator: "\n")
                expected.append((i, st, et, text, meta))
                raw += "\(i)\(nl)\(st) \(rng.pick(arrows)) \(et)\(meta.map { " \($0)" } ?? "")\(nl)\(lines.joined(separator: nl))\(nl)\(nl)"
            }

            let parsed = parser.parse(content: raw)
            XCTAssertEqual(parsed.count, expected.count)
            for (p, e) in zip(parsed, expected) {
                XCTAssertEqual(p.index, e.0)
                XCTAssertEqual(p.startTime, e.1)
                XCTAssertEqual(p.endTime, e.2)
                XCTAssertEqual(p.text, e.3)
                XCTAssertEqual(p.metadata, e.4)
            }
            // Write -> re-parse idempotence
            let reparsed = parser.parse(content: parser.write(paragraphs: parsed))
            XCTAssertEqual(reparsed.map(\.text), parsed.map(\.text))
            XCTAssertEqual(reparsed.map(\.metadata), parsed.map(\.metadata))
        }
    }

    // MARK: - Commit 59af281 & f5f12d2: VTT NOTE exclusion & cue settings preservation
    func testProperty_59af281_VTTNotesAndSettings() {
        var rng = SeededRNG(seed: 0x59AF281)
        let parser = VTTParser()

        for _ in 0..<150 {
            let cueCount = rng.int(in: 1...6)
            var raw = (rng.bool() ? "\u{FEFF}" : "") + "WEBVTT\n\n"
            var noteTokens: [String] = []
            var expectedTexts: [String] = []

            for _ in 0..<cueCount {
                if rng.bool() {
                    let noteToken = "NOTE_SECRET_\(rng.word(minLen: 6, maxLen: 10))"
                    noteTokens.append(noteToken)
                    raw += "NOTE\n\(noteToken)\n\n"
                }
                let st = String(format: "%02d:%02d.%03d", rng.int(in: 0...59), rng.int(in: 0...59), rng.int(in: 0...999))
                let et = String(format: "%02d:%02d.%03d", rng.int(in: 0...59), rng.int(in: 0...59), rng.int(in: 0...999))
                let text = "Cue \(rng.word())"
                expectedTexts.append(text)
                raw += "\(st) --> \(et) align:left\n\(text)\n\n"
            }

            let parsed = parser.parse(content: raw)
            XCTAssertEqual(parsed.map(\.text), expectedTexts)
            for nt in noteTokens {
                XCTAssertFalse(parsed.contains { $0.text.contains(nt) }, "NOTE leaked into cue text: \(nt)")
            }
        }
    }

    // MARK: - Commit f5f12d2: ASS dynamic Format column order, Dialogue vs Comment, commas in Text
    func testProperty_f5f12d2_ASSDynamicFormatAndCommas() {
        var rng = SeededRNG(seed: 0xF5F12D2)
        let baseFields = ["Layer", "Start", "End", "Style", "Actor", "MarginL", "Effect"]

        for _ in 0..<150 {
            let parser = ASSParser()
            var fields = baseFields
            // Deterministic Fisher-Yates shuffle
            for i in stride(from: fields.count - 1, through: 1, by: -1) {
                fields.swapAt(i, rng.int(in: 0...i))
            }
            fields.append("Text") // ASS spec: Text is always last

            var raw = "[Events]\nFormat: \(fields.joined(separator: ", "))\n"
            var expectedTexts: [String] = []
            var expectedIsComment: [Bool] = []

            for _ in 0..<rng.int(in: 1...6) {
                let isComment = rng.bool()
                expectedIsComment.append(isComment)
                let text = "\(rng.word()), \(rng.word()), Dialogue: \(rng.word())"
                expectedTexts.append(text)
                let values = fields.map { f -> String in
                    switch f {
                    case "Start": return "0:00:01.00"
                    case "End": return "0:00:02.00"
                    case "Text": return text
                    default: return rng.word(minLen: 1, maxLen: 6)
                    }
                }
                raw += "\(isComment ? "Comment" : "Dialogue"): \(values.joined(separator: ","))\n"
            }

            let parsed = parser.parse(content: raw)
            XCTAssertEqual(parsed.map(\.text), expectedTexts)
            let reparsed = ASSParser().parse(content: parser.write(paragraphs: parsed))
            XCTAssertEqual(reparsed.map(\.text), expectedTexts)
            XCTAssertEqual(reparsed.map { $0.metadata?.contains("type=comment") ?? false }, expectedIsComment)
        }
    }

    // MARK: - Commits 6d19771 & 71cff0a: Modern HF Hub ID, path resolution, and full deletion
    @MainActor
    func testProperty_6d19771_HubCacheResolutionAndDeletion() throws {
        var rng = SeededRNG(seed: 0x6D19771)
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("prop-hub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { AppConfiguration.resetHubPath(); try? FileManager.default.removeItem(at: tempRoot) }
        AppConfiguration.updateHubPath(tempRoot)

        let manager = ModelManager()
        let tokenizers = ["tokenizer.json", "vocab.json", "tokenizer.model"]
        let weights = ["model.safetensors", "model.safetensors.index.json", "pytorch_model.bin", "model.onnx"]

        for _ in 0..<40 {
            let modelId = "\(rng.word(minLen: 3, maxLen: 8))/\(rng.word(minLen: 3, maxLen: 8))"
            let modernId = AppConfiguration.getModernHubId(modelId: modelId)
            XCTAssertTrue(modernId.hasPrefix("models--"))
            XCTAssertFalse(modernId.contains("/"))

            let snapDir = tempRoot.appendingPathComponent(modernId).appendingPathComponent("snapshots/rev1")
            let lockDir = tempRoot.appendingPathComponent(".locks").appendingPathComponent(modernId)
            try FileManager.default.createDirectory(at: snapDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)

            let hasConfig = rng.bool(), hasTok = rng.bool(), hasWeight = rng.bool()
            if hasConfig { try "{}".write(to: snapDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8) }
            if hasTok { try "{}".write(to: snapDir.appendingPathComponent(rng.pick(tokenizers)), atomically: true, encoding: .utf8) }
            if hasWeight { try "w".write(to: snapDir.appendingPathComponent(rng.pick(weights)), atomically: true, encoding: .utf8) }

            XCTAssertEqual(AppConfiguration.isModelFullyDownloaded(modelId: modelId), hasConfig && hasTok && hasWeight)

            manager.deleteModel(modelId: modelId)
            XCTAssertFalse(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent(modernId).path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: lockDir.path))
        }
    }

    // MARK: - Commits cac1618 & f363042: Startup model selection & active status sync
    @MainActor
    func testProperty_cac1618_ModelSelectionResolution() {
        var rng = SeededRNG(seed: 0xCAC1618)
        for _ in 0..<300 {
            let n = rng.int(in: 0...6)
            let models = (0..<n).map { i in
                ModelInfo(id: "org/m\(i)", name: "m\(i)", size: "1 GB", isDownloaded: rng.bool())
            }
            let current = rng.bool() ? "" : "org/m\(rng.int(in: 0...max(0, n)))"
            let resolved = ModelManager.resolveSelectedModel(current: current, models: models)
            let downloaded = models.filter(\.isDownloaded)

            if downloaded.isEmpty {
                XCTAssertEqual(resolved, "")
            } else if downloaded.count == 1 {
                XCTAssertEqual(resolved, downloaded[0].id)
            } else if downloaded.contains(where: { $0.id == current }) {
                XCTAssertEqual(resolved, current)
            } else {
                XCTAssertEqual(resolved, "")
            }
            // Global invariant: non-empty selection MUST be downloaded
            if !resolved.isEmpty {
                XCTAssertTrue(models.contains { $0.id == resolved && $0.isDownloaded })
            }
        }
    }

    // MARK: - Commits 7cd1cd3, 90d422f, b885970: Batch filtering, dedup, status-guarded updates, output collision avoidance
    func testProperty_7cd1cd3_BatchControllerFilteringAndCollisions() throws {
        var rng = SeededRNG(seed: 0x7CD1CD3)
        let supported = ["srt", "vtt", "ass", "md", "markdown", "txt"]
        let unsupported = ["pdf", "jpg", "mp4", "docx", "zip"]
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prop-ctrl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        for _ in 0..<80 {
            let controller = TranslationController()
            var urls: [URL] = []
            for _ in 0..<rng.int(in: 1...15) {
                let hidden = rng.bool()
                let ext = rng.bool() ? rng.pick(supported) : rng.pick(unsupported)
                let name = (hidden ? "." : "") + rng.word(minLen: 2, maxLen: 6) + "." + ext
                let u = tempDir.appendingPathComponent(name)
                urls.append(u)
                if rng.bool() { urls.append(u) } // intentional duplicate
            }
            controller.addFiles(urls, sourceLang: nil, targetLang: "English")

            // Property 1: No hidden or unsupported files
            for t in controller.tasks {
                XCTAssertFalse(t.fileName.hasPrefix("."))
                XCTAssertTrue(supported.contains(t.sourceURL.pathExtension.lowercased()))
            }
            // Property 2: Strictly unique sourceURLs
            XCTAssertEqual(Set(controller.tasks.map(\.sourceURL)).count, controller.tasks.count)

            // Property 3: Bulk target language update NEVER mutates non-pending tasks
            for i in controller.tasks.indices where rng.bool() {
                controller.tasks[i].status = .failed("err")
            }
            let nonPendingBefore = controller.tasks.filter { $0.status != .pending }.map { ($0.id, $0.targetLang) }
            controller.updatePendingTasksTargetLanguage(to: "Japanese (Japan)")
            let nonPendingAfter = controller.tasks.filter { $0.status != .pending }.map { ($0.id, $0.targetLang) }
            XCTAssertEqual(nonPendingBefore.map(\.1), nonPendingAfter.map(\.1))
        }

        // Property 4: generateOutputURL NEVER overwrites an existing file
        let controller = TranslationController()
        controller.exportDirectory = tempDir
        let src = tempDir.appendingPathComponent("sample.srt")
        for _ in 0..<10 {
            let out = controller.generateOutputURL(for: src, targetLang: "Chinese (Simplified)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
            try "x".write(to: out, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Commits efd9314, 8b1b00b, bf5699c: LanguageManager consistency & auto-switch
    func testProperty_efd9314_LanguageManagerAndAutoSwitch() {
        let langs = LanguageManager.supportedLanguages
        XCTAssertEqual(langs, langs.sorted(), "supportedLanguages must be strictly sorted")
        XCTAssertEqual(Set(langs).count, langs.count, "supportedLanguages must be deduplicated")

        let shortCodes = langs.map { LanguageManager.getShortCode(for: $0) }
        XCTAssertEqual(Set(shortCodes).count, langs.count, "Every supported language must have a unique short code")

        for lang in langs {
            XCTAssertFalse(LanguageManager.getCode(for: lang).isEmpty)
            let next = LanguageManager.autoSwitchTarget(detected: lang, currentTarget: lang)
            XCTAssertNotEqual(next, lang, "Auto-switch must break detected == target cycle for \(lang)")
        }
    }

    // MARK: - Commits d91114b & b04cd24: TimeFormatter safety for edge doubles
    func testProperty_d91114b_TimeFormatterNeverTraps() {
        var rng = SeededRNG(seed: 0xD91114B)
        let edges: [TimeInterval?] = [nil, -100, -0.001, 0, 0.5, 59.9, 60, 3599, 3600, .nan, .infinity, -.infinity, Double(Int.max), 1e30]
        for e in edges {
            let res = TimeFormatter.formatETA(e)
            XCTAssertTrue(res == "--:--" || res.contains(":"))
        }
        for _ in 0..<300 {
            let t = Double(rng.int(in: 0...100_000)) + Double(rng.int(in: 0...999)) / 1000.0
            let res = TimeFormatter.formatETA(t)
            let parts = res.split(separator: ":")
            XCTAssertEqual(parts.count, 2)
            let secs = Int(parts[1])!
            XCTAssertTrue((0...59).contains(secs))
        }
    }

    // MARK: - Commit 88ffbd3: TextSplitter lossless reconstruction
    func testProperty_88ffbd3_TextSplitterLossless() {
        var rng = SeededRNG(seed: 0x88FFBD3)
        let seps = [". ", "! ", "? ", "。", "！", "？", "\n", "\n\n", " "]
        for _ in 0..<250 {
            let nParts = rng.int(in: 0...40)
            let text = (0..<nParts).map { _ in (rng.bool() ? rng.word(minLen: 0, maxLen: 15) : "") + rng.pick(seps) }.joined()
            let limit = rng.int(in: 1...80)
            let chunks = TextSplitter.split(text: text, maxChunkLength: limit)
            let rebuilt = chunks.map { $0.text + $0.separator }.joined()
            XCTAssertEqual(rebuilt, text, "TextSplitter lost data for limit=\(limit), text=\(text.debugDescription)")
        }
    }
}
