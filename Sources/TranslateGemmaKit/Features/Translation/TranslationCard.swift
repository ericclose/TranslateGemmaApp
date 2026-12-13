import SwiftUI
import AppKit

struct TranslationCard<HeaderTitle: View, Actions: View>: View {
    @ViewBuilder let title: HeaderTitle
    @Binding var text: String
    let isReadOnly: Bool, placeholder: String
    var textColor: Color = .primary
    let containerWidth: CGFloat, isHovered: Bool
    @ViewBuilder let actions: Actions
    @Environment(\.colorScheme) var colorScheme

    private var fontSize: CGFloat { max(14, min(18, containerWidth / 65)) }
    private var geometryPadding: CGFloat { containerWidth > 1200 ? 40 : 28 }

    var body: some View {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium).rounded() ?? .systemFont(ofSize: fontSize, weight: .medium)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                title.frame(maxWidth: .infinity, alignment: .leading)
                actions.frame(maxWidth: .infinity, alignment: .trailing)
            }.frame(height: 32)

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(.system(size: fontSize, weight: .medium, design: .rounded))
                        .foregroundColor(.secondary.opacity(0.4)).allowsHitTesting(false).padding(.top, 4).padding(.leading, 5)
                }
                NativeTextEditor(
                    text: isReadOnly ? .constant(text) : $text, font: font,
                    textColor: (isReadOnly && textColor != .primary) ? .systemBlue : .labelColor, isReadOnly: isReadOnly
                )
                .padding(.bottom, 10).padding(.top, 5)
                .frame(minHeight: isReadOnly ? nil : 250)
            }
        }
        .padding(.horizontal, geometryPadding).padding(.bottom, geometryPadding).padding(.top, geometryPadding * 0.6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
                LinearGradient(colors: [.white.opacity(colorScheme == .dark ? 0.15 : 0.6), .white.opacity(colorScheme == .dark ? 0.05 : 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        })
        .shadow(color: .black.opacity(isHovered ? 0.12 : 0.06), radius: isHovered ? 30 : 20, y: isHovered ? 15 : 10)
        .scaleEffect(isHovered ? 1.005 : 1.0)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: isHovered)
    }
}
