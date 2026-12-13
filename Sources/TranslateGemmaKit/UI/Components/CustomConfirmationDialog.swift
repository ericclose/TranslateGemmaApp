import SwiftUI

public struct CustomConfirmationDialog: View {
    public enum Style {
        case info, warning, destructive
        var color: Color { self == .info ? .blue : (self == .warning ? .orange : .red) }
        var icon: String { self == .info ? "questionmark.circle.fill" : (self == .warning ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill") }
        var gradient: LinearGradient {
            let colors: [Color] = self == .info ? [.blue, .indigo] : (self == .warning ? [.orange, .yellow] : [.red, .orange])
            return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    let title: String, message: String, confirmTitle: String, style: Style
    let onConfirm: () -> Void, onCancel: () -> Void
    @Environment(\.colorScheme) var colorScheme

    public init(title: String, message: String, confirmTitle: String, style: Style = .info, onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.title = title; self.message = message; self.confirmTitle = confirmTitle
        self.style = style; self.onConfirm = onConfirm; self.onCancel = onCancel
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.5 : 0.3).ignoresSafeArea().onTapGesture(perform: onCancel)
            VStack(spacing: 24) {
                ZStack {
                    Circle().fill(style.color.opacity(0.1)).frame(width: 56, height: 56)
                    Image(systemName: style.icon).font(.system(size: 24, weight: .bold)).foregroundColor(style.color)
                }.padding(.top, 8)
                VStack(spacing: 8) {
                    Text(title).font(.system(size: 20, weight: .black, design: .rounded))
                    Text(message).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(.secondary).multilineTextAlignment(.center).lineSpacing(2)
                }.padding(.horizontal, 16)
                HStack(spacing: 12) {
                    Button(action: onCancel) {
                        Text("Cancel").font(.system(size: 14, weight: .bold, design: .rounded)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5)))
                    }.buttonStyle(.plain)
                    Button(action: onConfirm) {
                        Text(confirmTitle).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Capsule().fill(style.gradient).shadow(color: style.color.opacity(0.3), radius: 8, y: 4))
                    }.buttonStyle(.plain)
                }
            }
            .padding(32)
            .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(.regularMaterial).overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5)))
            .shadow(color: .black.opacity(0.25), radius: 40, y: 20).frame(width: 360)
            .transition(.asymmetric(insertion: .scale(scale: 0.95).combined(with: .opacity).animation(.spring(response: 0.4, dampingFraction: 0.7)),
                                    removal: .scale(scale: 1.05).combined(with: .opacity).animation(.easeIn(duration: 0.15))))
        }.zIndex(100)
    }
}
