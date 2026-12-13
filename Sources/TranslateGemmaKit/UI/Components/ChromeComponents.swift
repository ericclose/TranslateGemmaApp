import SwiftUI
import AppKit
import Combine

public struct ModeSwitcher: View {
    @Binding var selectedMode: TranslationMode
    let accentColor: Color
    @Namespace private var ns
    public init(selectedMode: Binding<TranslationMode>, accentColor: Color) { self._selectedMode = selectedMode; self.accentColor = accentColor }
    public var body: some View {
        HStack(spacing: 0) {
            ForEach(TranslationMode.allCases, id: \.self) { m in
                Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { selectedMode = m } }) {
                    Text(m.rawValue).font(.system(size: 12, weight: .bold, design: .rounded)).padding(.horizontal, 16).padding(.vertical, 8)
                        .background(ZStack { if selectedMode == m { Capsule().fill(accentColor).matchedGeometryEffect(id: "mode", in: ns) } })
                        .foregroundColor(selectedMode == m ? .white : .secondary)
                }.buttonStyle(.plain)
            }
        }.padding(4).background(Capsule().fill(.ultraThinMaterial)).overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }
}

public struct LanguageSelectorButton: View {
    let title: String, isAuto: Bool, detectedLanguage: String?, accentColor: Color, action: () -> Void
    public init(title: String, isAuto: Bool = false, detectedLanguage: String? = nil, accentColor: Color, action: @escaping () -> Void) {
        self.title = title; self.isAuto = isAuto; self.detectedLanguage = detectedLanguage; self.accentColor = accentColor; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isAuto ? "sparkles" : "character.bubble.fill").font(.system(size: 10)).foregroundColor(accentColor)
                Text(isAuto ? (detectedLanguage.map { "Auto: \($0)" } ?? "Auto Detect") : title).font(.system(size: 12, weight: .bold, design: .rounded)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 7).padding(.horizontal, 12)
            .background(ZStack { Capsule().fill(.ultraThinMaterial); Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5) })
        }.buttonStyle(.plain)
    }
}

public struct LiquidBackground: View {
    @State private var t: Float = 0
    let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    @Environment(\.colorScheme) var colorScheme
    var accentColor: Color = .blue
    public init(accentColor: Color = .blue) { self.accentColor = accentColor }
    public var body: some View {
        if #available(macOS 15.0, *) {
            MeshGradient(width: 3, height: 3,
                points: [[0,0],[0.5,0],[1,0],[0,0.5],[0.5+0.15*sin(t*0.8),0.5+0.15*cos(t*1.2)],[1,0.5],[0,1],[0.5,1],[1,1]],
                colors: colorScheme == .dark
                    ? [accentColor.opacity(0.3),.indigo.opacity(0.2),accentColor.opacity(0.2),accentColor.opacity(0.1),.black,.indigo.opacity(0.1),accentColor.opacity(0.2),accentColor.opacity(0.3),.indigo.opacity(0.2)]
                    : [accentColor.opacity(0.15),accentColor.opacity(0.1),.white,.indigo.opacity(0.05),accentColor.opacity(0.2),accentColor.opacity(0.1),.white,accentColor.opacity(0.15),.indigo.opacity(0.1)]
            ).onReceive(timer) { _ in t += 0.015 }.ignoresSafeArea().blur(radius: 40).animation(.easeInOut(duration: 1.0), value: accentColor)
        } else {
            LinearGradient(colors: colorScheme == .dark ? [.black, accentColor.opacity(0.2), .indigo.opacity(0.1)] : [.white, accentColor.opacity(0.1), accentColor.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea().animation(.easeInOut(duration: 1.0), value: accentColor)
        }
    }
}

public struct TitleBarView: NSViewRepresentable {
    public init() {}
    public func makeNSView(context: Context) -> NSView { DraggableNSView() }
    public func updateNSView(_ nsView: NSView, context: Context) {}
    class DraggableNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { event.clickCount == 2 ? window?.zoom(nil) : super.mouseDown(with: event) }
    }
}

public struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material, blendingMode: NSVisualEffectView.BlendingMode
    public init(material: NSVisualEffectView.Material, blendingMode: NSVisualEffectView.BlendingMode) { self.material = material; self.blendingMode = blendingMode }
    public func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = material; v.blendingMode = blendingMode; v.state = .active; return v }
    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) { nsView.material = material; nsView.blendingMode = blendingMode }
}

public struct OrnamentButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) var colorScheme
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .bold)).frame(width: 32, height: 32)
            .background(ZStack { Circle().fill(.ultraThinMaterial); Circle().strokeBorder(.white.opacity(colorScheme == .dark ? 0.1 : 0.4), lineWidth: 0.5) })
            .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0).opacity(configuration.isPressed ? 0.8 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
