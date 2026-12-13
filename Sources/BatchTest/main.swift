import Foundation
import TranslateGemmaKit

@MainActor
func runAutomation() async {
    let modelId = "mlx-community/translategemma-4b-it-4bit"
    let home = FileManager.default.homeDirectoryForCurrentUser
    let sourceDir = home.appendingPathComponent("Downloads/test")
    let exportDir = home.appendingPathComponent("Downloads/test2")
    let reportPath = home.appendingPathComponent("Documents/TranslateGemma_TestReport.md")

    var report = "# TranslateGemma Automation Test Report\n\nGenerated on: \(Date())\n\n"
    let service = TranslationService()
    do {
        try await service.loadModel(modelId: modelId)
        try await service.prewarm()
        report += "- Model loaded & prewarmed: `\(modelId)`\n"
        let zh = try await service.translate(text: "The quick brown fox jumps over the lazy dog.", sourceLang: "English", targetLang: "Chinese (Simplified)")
        report += "- EN->ZH: `\(zh)`\n"
        let controller = TranslationController()
        controller.exportDirectory = exportDir
        if let files = try? FileManager.default.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil) {
            controller.addFiles(files, sourceLang: nil, targetLang: "English")
            await controller.runBatch(translationService: service, selectedModelId: modelId)
            for t in controller.tasks { report += "- `\(t.fileName)`: \(t.status.description)\n" }
        }
    } catch {
        report += "- Error: \(error.localizedDescription)\n"
    }
    try? report.write(to: reportPath, atomically: true, encoding: .utf8)
}

Task { @MainActor in await runAutomation(); exit(0) }
RunLoop.main.run()
