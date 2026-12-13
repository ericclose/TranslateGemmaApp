import SwiftUI
import UniformTypeIdentifiers

public struct TranslationView: View {
    @Environment(ModelManager.self) private var modelManager
    @Environment(TranslationService.self) private var translationService
    @State private var translationController = TranslationController()
    @AppStorage("selectedModelId") private var selectedModelId = ""

    @State private var mode: TranslationMode = .plainText
    @State private var inputText = ""
    @State private var outputText = ""
    @State private var sourceLanguage = "Auto"
    @State private var targetLanguage = "English"
    @State private var showModelDashboard = false
    @State private var showErrorAlert = false
    @State private var showStopConfirmation = false
    @State private var isHoveringSource = false
    @State private var isHoveringTarget = false
    @State private var isDraggingOver = false
    @State private var showSourcePicker = false
    @State private var showTargetPicker = false
    @State private var errorMessage: String? = nil
    @State private var currentTask: Task<Void, Never>? = nil

    private let accent: Color = .blue
    private var detectedSource: String? { LanguageManager.detectLanguage(for: inputText) }
    private var isBatchFinished: Bool {
        !translationController.isBatchProcessing && !translationController.tasks.isEmpty &&
        translationController.tasks.allSatisfy { if case .completed = $0.status { return true }; if case .failed = $0.status { return true }; return false }
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            if mode == .plainText {
                GeometryReader { geo in
                    PlainTextTranslationView(inputText: $inputText, outputText: $outputText, isHoveringSource: $isHoveringSource, isHoveringTarget: $isHoveringTarget, geometry: geo, currentAccentColor: accent, sourceActions: AnyView(sourceActions), targetActions: AnyView(targetActions))
                }.transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                GeometryReader { geo in
                    FileModeView(translationController: translationController, geometry: geo, currentAccentColor: accent, importBatchFiles: importBatchFiles, selectExportDirectory: selectExportDirectory)
                }.transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity)))
            }
            Spacer()
            bottomBar
        }
        .ignoresSafeArea(edges: .top)
        .background(ZStack { LiquidBackground(accentColor: accent); VisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow).ignoresSafeArea() }.allowsHitTesting(false))
        .frame(minWidth: 1000, minHeight: 700)
        .navigationTitle("TranslateGemma")
        .onDrop(of: [.fileURL], isTargeted: $isDraggingOver, perform: handleDrop)
        .overlay { if isDraggingOver { dropOverlay } }
        .sheet(isPresented: $showModelDashboard) { ModelDashboardView(selectedModelId: $selectedModelId).environment(modelManager) }
        .alert("Error", isPresented: $showErrorAlert, presenting: errorMessage) { _ in Button("OK") { errorMessage = nil } } message: { Text($0) }
        .onAppear {
            Task {
                await modelManager.fetchCollectionModels()
                selectedModelId = ModelManager.resolveSelectedModel(current: selectedModelId, models: modelManager.models)
                if !modelManager.models.contains(where: \.isDownloaded) { showModelDashboard = true }
            }
        }
        .onChange(of: inputText) { _, val in
            translationService.recordActivity()
            if val.isEmpty { cancelTranslation(); outputText = "" }
            else if sourceLanguage == "Auto", let d = detectedSource {
                let next = LanguageManager.autoSwitchTarget(detected: d, currentTarget: targetLanguage)
                if next != targetLanguage { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { targetLanguage = next } }
            }
        }
        .onChange(of: targetLanguage) { _, val in if mode == .file { translationController.updatePendingTasksTargetLanguage(to: val) } }
        .onChange(of: sourceLanguage) { _, val in
            guard mode == .file else { return }
            let src = val == "Auto" ? nil : val
            for i in translationController.tasks.indices where translationController.tasks[i].status == .pending { translationController.tasks[i].sourceLang = src }
        }
        .overlay {
            if showStopConfirmation {
                CustomConfirmationDialog(
                    title: mode == .plainText ? "Stop Translation" : "Stop Processing",
                    message: "Are you sure you want to stop the current process? Unsaved progress will be lost.",
                    confirmTitle: "Stop", style: .destructive,
                    onConfirm: { withAnimation { cancelTranslation(); showStopConfirmation = false } },
                    onCancel: { withAnimation { showStopConfirmation = false } }
                )
            }
        }
    }

    private var headerBar: some View {
        VStack(spacing: 12) {
            Text("TranslateGemma").font(.system(size: 13, weight: .black, design: .rounded)).foregroundColor(accent)
            ModeSwitcher(selectedMode: $mode, accentColor: accent)
            HStack(spacing: 0) {
                LanguageSelectorButton(title: sourceLanguage, isAuto: sourceLanguage == "Auto", detectedLanguage: detectedSource, accentColor: accent) { showSourcePicker.toggle() }
                    .frame(maxWidth: .infinity)
                    .popover(isPresented: $showSourcePicker) { LanguagePickerView(selectedLanguage: $sourceLanguage, isPresented: $showSourcePicker, includeAuto: true, accentColor: accent) }
                Button(action: swapLanguages) {
                    Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundColor(accent)
                        .frame(width: 24, height: 24).background(Circle().fill(.ultraThinMaterial)).opacity(translationService.isTranslating ? 0.5 : 1.0)
                }.buttonStyle(.plain).disabled(translationService.isTranslating).padding(.horizontal, 16)
                LanguageSelectorButton(title: targetLanguage, accentColor: accent) { showTargetPicker.toggle() }
                    .frame(maxWidth: .infinity)
                    .popover(isPresented: $showTargetPicker) { LanguagePickerView(selectedLanguage: $targetLanguage, isPresented: $showTargetPicker, includeAuto: false, accentColor: accent) }
            }.frame(width: 440)
        }
        .frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 15)
        .overlay(alignment: .topTrailing) {
            Button(action: { showModelDashboard = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "cpu").font(.system(size: 10, weight: .bold)).foregroundColor(accent)
                    Text("Model Library").font(.system(size: 11, weight: .bold, design: .rounded))
                }.padding(.horizontal, 12).padding(.vertical, 7)
                .background(ZStack { Capsule().fill(.ultraThinMaterial); Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) })
            }.buttonStyle(.plain).padding(.trailing, 40).padding(.top, 12)
        }
        .background(TitleBarView().frame(height: 120).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).ignoresSafeArea())
    }

    private var bottomBar: some View {
        ZStack(alignment: .bottom) {
            HStack { SystemStatusBar().padding(.leading, 40); Spacer() }
            Group {
                if mode == .plainText {
                    let active = translationService.isTranslating
                    pillAction(icon: active ? "stop.circle.fill" : "sparkles", title: active ? "Stop Translation" : "Translate Now", width: 220,
                               color: inputText.isEmpty ? .gray : (active ? .red : accent), disabled: inputText.isEmpty && !active) {
                        active ? (showStopConfirmation = true) : translateAction()
                    }
                } else if !translationController.tasks.isEmpty {
                    let proc = translationController.isBatchProcessing
                    pillAction(icon: isBatchFinished ? "checkmark.circle.fill" : (proc ? "stop.circle.fill" : "play.fill"),
                               title: isBatchFinished ? "Finish" : (proc ? "Stop Processing" : "Start Processing"), width: 240,
                               color: isBatchFinished ? .green : (proc ? .red : accent), disabled: false) {
                        if isBatchFinished { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { translationController.clearTasks() } }
                        else if proc { showStopConfirmation = true } else { startBatchAction() }
                    }
                }
            }.padding(.bottom, 10)

            if ((mode == .plainText && !inputText.isEmpty) || (mode == .file && !translationController.tasks.isEmpty)), translationService.totalTimeTaken != nil {
                HStack {
                    Spacer()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Total Time").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                        Text(TimeFormatter.formatETA(translationService.totalTimeTaken)).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundColor(accent)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(.ultraThinMaterial).shadow(color: .black.opacity(0.05), radius: 5, y: 2))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                    .transition(.opacity.combined(with: .move(edge: .trailing))).padding(.trailing, 40).padding(.bottom, 10)
                }
            }
        }.padding(.vertical, 40)
    }

    private func pillAction(icon: String, title: String, width: CGFloat, color: Color, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) { Image(systemName: icon); Text(title) }.font(.system(size: 18, weight: .bold, design: .rounded))
                .frame(width: width, height: 56)
                .background(Capsule().fill(LinearGradient(colors: disabled ? [.gray.opacity(0.3)] : [color, color.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .foregroundColor(disabled ? .secondary : .white)
                .shadow(color: color.opacity(disabled ? 0 : 0.3), radius: 15, y: 8)
        }.buttonStyle(.plain).disabled(disabled)
    }

    private var dropOverlay: some View {
        ZStack {
            Color.black.opacity(0.2)
            RoundedRectangle(cornerRadius: 30).strokeBorder(accent, style: StrokeStyle(lineWidth: 4, dash: [10, 10])).padding(40)
            VStack(spacing: 24) {
                Image(systemName: "doc.on.doc.fill").font(.system(size: 72)).foregroundColor(accent).shadow(color: accent.opacity(0.4), radius: 20)
                Text("Drop files to process").font(.system(size: 28, weight: .black, design: .rounded)).foregroundColor(.white)
            }
        }.background(.ultraThinMaterial).ignoresSafeArea()
    }

    private var sourceActions: some View {
        HStack(spacing: 8) {
            if !inputText.isEmpty {
                Button(action: { withAnimation { inputText = ""; outputText = "" } }) { Image(systemName: "xmark.circle.fill") }.buttonStyle(OrnamentButtonStyle())
            }
        }
    }

    private var targetActions: some View {
        HStack(spacing: 8) {
            Button(action: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(outputText, forType: .string) }) { Image(systemName: "doc.on.doc") }.buttonStyle(OrnamentButtonStyle()).disabled(outputText.isEmpty)
            ShareLink(item: outputText) { Image(systemName: "square.and.arrow.up") }.buttonStyle(OrnamentButtonStyle()).disabled(outputText.isEmpty).help("Share Text")
            Button(action: exportToFile) { Image(systemName: "square.and.arrow.down") }.buttonStyle(OrnamentButtonStyle()).disabled(outputText.isEmpty).help("Export as TXT")
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !translationController.isBatchProcessing else { return false }
        Task {
            var urls: [URL] = []
            for p in providers {
                if let item = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil),
                   let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) { urls.append(url) }
            }
            if !urls.isEmpty {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    mode = .file; translationController.addFiles(urls, sourceLang: sourceLanguage == "Auto" ? nil : sourceLanguage, targetLang: targetLanguage)
                }
            }
        }
        return true
    }

    private func cancelTranslation() { currentTask?.cancel(); currentTask = nil }

    private func selectExportDirectory() {
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true; p.prompt = "Select Export Folder"
        if p.runModal() == .OK, let u = p.url { withAnimation { translationController.exportDirectory = u } }
    }

    private func importBatchFiles() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [.text, .plainText, UTType(filenameExtension: "srt")!, UTType(filenameExtension: "vtt")!, UTType(filenameExtension: "ass")!, UTType("public.markdown") ?? .plainText]
        if p.runModal() == .OK { translationController.addFiles(p.urls, sourceLang: sourceLanguage == "Auto" ? nil : sourceLanguage, targetLang: targetLanguage) }
    }

    private func translateAction() {
        guard !selectedModelId.isEmpty else { showModelDashboard = true; return }
        cancelTranslation()
        currentTask = Task {
            do {
                try await translationService.loadModel(modelId: selectedModelId); outputText = ""
                _ = try await translationService.translate(text: inputText, sourceLang: sourceLanguage == "Auto" ? nil : sourceLanguage, targetLang: targetLanguage) { chunk in
                    if !Task.isCancelled { outputText += chunk }
                }
            } catch is CancellationError {
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription; showErrorAlert = true } }
            currentTask = nil
        }
    }

    private func startBatchAction() {
        guard !selectedModelId.isEmpty else { showModelDashboard = true; return }
        cancelTranslation()
        currentTask = Task { await translationController.runBatch(translationService: translationService, selectedModelId: selectedModelId); currentTask = nil }
    }

    private func exportToFile() {
        let p = NSSavePanel(); p.allowedContentTypes = [.plainText]; p.nameFieldStringValue = "Translation.txt"
        if p.runModal() == .OK, let u = p.url { try? outputText.write(to: u, atomically: true, encoding: .utf8) }
    }

    private func swapLanguages() {
        let oldSource = sourceLanguage, oldTarget = targetLanguage
        sourceLanguage = oldTarget; targetLanguage = oldSource == "Auto" ? (detectedSource ?? "English") : oldSource
        if !outputText.isEmpty { inputText = outputText; outputText = "" }
    }
}
