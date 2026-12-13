import XCTest
import Foundation
@testable import TranslateGemmaKit

/// Executable verification of implicit invariants (proven properties & concrete counterexamples).
final class InvariantVerificationTests: XCTestCase {

    // I1: MarkdownParser lossless reconstruction (FIXED for indented blank lines & trailing spaces)
    func testI1_MarkdownLosslessAndPlaceholderCollisionCounterexample() {
        let parser = MarkdownParser()
        // Previously broken counterexamples — now FIXED and verified:
        for edge in ["    \nfoo", "foo\n    ", "# Hello   ", "> Quote   \n- Item   ", "a\r\nb\r\n"] {
            let chunks = parser.parseForTranslation(content: edge)
            let texts = chunks.compactMap { c -> String? in
                guard case .text(let t, let phs) = c else { return nil }
                var s = t; for (k, v) in phs { s = s.replacingOccurrences(of: k, with: v) }; return s
            }
            XCTAssertEqual(parser.assemble(chunks: chunks, translatedTexts: texts), edge)
        }

        // Structural COUNTEREXAMPLE to universal placeholder round-trip:
        // If source text literally contains `<ph id="0"/>`, inline scanning turns `<ph id="0"/>` itself into `<ph id="0"/>`
        // AND if a second inline element exists, literal `<ph id="1"/>` collides with placeholder replacement!
        let adversarial = "Literal <ph id=\"0\"/> and `code`"
        let chunks = parser.parseForTranslation(content: adversarial)
        if case .text(let t, let phs) = chunks[0] {
            // Here `<ph id="0"/>` matched as HTML tag -> ph 0, `code` -> ph 1, so phs["<ph id=\"0\"/>"] == "<ph id=\"0\"/>"
            XCTAssertEqual(phs.count, 2)
            XCTAssertTrue(t.contains("<ph id=\"0\"/>"))
        }
    }

    // I2: TextSplitter losslessness (FIXED for separator-only strings) & Counterexample to hard maxChunkLength bound
    func testI2_TextSplitterLosslessAndBoundCounterexample() {
        // Previously broken counterexample — now FIXED:
        let sepOnly = "\n\n\n"
        let chunks = TextSplitter.split(text: sepOnly, maxChunkLength: 1)
        XCTAssertEqual(chunks.map { $0.text + $0.separator }.joined(), sepOnly)

        // Proven COUNTEREXAMPLE to strict bound `chunk.text.count <= maxChunkLength`:
        // An indivisible sentence without punctuation/newlines exceeds maxChunkLength.
        let atomic = String(repeating: "a", count: 50)
        let atomicChunks = TextSplitter.split(text: atomic, maxChunkLength: 10)
        XCTAssertEqual(atomicChunks.count, 1)
        XCTAssertGreaterThan(atomicChunks[0].text.count, 10, "Counterexample: indivisible sentence exceeds maxChunkLength")
    }

    // I3: SRTParser blank-line counterexample (structural SRT format limitation)
    func testI3_SRTBlankLineCounterexample() {
        let parser = SRTParser()
        let cue = SubtitleParagraph(index: 1, startTime: "00:00:01,000", endTime: "00:00:02,000", text: "Line 1\n\nLine 2")
        let reparsed = parser.parse(content: parser.write(paragraphs: [cue]))
        // Counterexample: embedded blank line terminates the SRT cue, dropping "Line 2"
        XCTAssertNotEqual(reparsed.first?.text, cue.text)
    }

    // I4: ASSParser metadata delimiter collision counterexample (structural ';' / '=' encoding limitation)
    func testI4_ASSMetadataDelimiterCounterexample() {
        let parser = ASSParser()
        let ass = """
        [Events]
        Format: Layer, Start, End, Style, Actor, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,Bob;Alice=1,Hello
        """
        let parsed = parser.parse(content: ass)
        let written = parser.write(paragraphs: parsed)
        // Counterexample: Actor "Bob;Alice=1" splits on ';' in metadata deserialization, corrupting Actor to "Bob"
        XCTAssertFalse(written.contains("Bob;Alice=1"), "Counterexample: ';' in ASS field corrupts metadata round-trip")
    }

    // I5: LanguageManager injectivity (PROVEN after single-table refactor)
    func testI5_LanguageManagerBijectionAndUniqueShortCodes() {
        for lang in LanguageManager.supportedLanguages {
            let code = LanguageManager.getCode(for: lang)
            XCTAssertEqual(LanguageManager.getName(for: code), lang, "Exact code->name bijection failed for \(lang) -> \(code)")
        }
    }

    // I6: AppConfiguration.getModernHubId non-injectivity counterexample
    func testI6_ModernHubIdCollisionCounterexample() {
        let a = "org/repo--v1"
        let b = "org--repo/v1"
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(AppConfiguration.getModernHubId(modelId: a), AppConfiguration.getModernHubId(modelId: b))
    }

    // I7: TimeFormatter overflow fix verified
    func testI7_TimeFormatterOverflowFixed() {
        XCTAssertEqual(TimeFormatter.formatETA(1e20), "--:--")
        XCTAssertEqual(TimeFormatter.formatETA(Double(Int.max)), "--:--")
    }

    // I8: SystemMonitor RAM/CPU bounds verified
    func testI8_SystemMonitorBounds() {
        let monitor = SystemMonitor()
        monitor.stopMonitoring()
        XCTAssertGreaterThanOrEqual(monitor.cpuUsage, 0.0)
        XCTAssertLessThanOrEqual(monitor.cpuUsage, 1.0)
        XCTAssertGreaterThanOrEqual(monitor.ramUsed, 0.0)
        if monitor.ramTotal > 0 { XCTAssertLessThanOrEqual(monitor.ramUsed, monitor.ramTotal) }
        XCTAssertGreaterThanOrEqual(monitor.gpuUsage, 0.0)
        XCTAssertLessThanOrEqual(monitor.gpuUsage, 1.0)
    }

    // I9: TranslationTask value-semantics Equatable (FIXED)
    func testI9_TranslationTaskEquatableReflectsStateChanges() {
        let url = URL(fileURLWithPath: "/tmp/a.srt")
        let t1 = TranslationTask(sourceURL: url, targetLang: "English")
        var t2 = t1
        XCTAssertEqual(t1, t2)
        t2.status = .processing
        XCTAssertNotEqual(t1, t2, "Mutating status must produce inequality for SwiftUI diffing")
    }
}
