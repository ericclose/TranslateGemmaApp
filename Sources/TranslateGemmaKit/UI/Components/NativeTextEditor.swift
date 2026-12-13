import SwiftUI
import AppKit

public struct NativeTextEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor = .labelColor
    var isReadOnly: Bool = false

    public init(text: Binding<String>, font: NSFont, textColor: NSColor = .labelColor, isReadOnly: Bool = false) {
        self._text = text; self.font = font; self.textColor = textColor; self.isReadOnly = isReadOnly
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true; sv.autohidesScrollers = true; sv.scrollerStyle = .overlay; sv.drawsBackground = false
        let tv = NSTextView()
        tv.delegate = context.coordinator; tv.font = font; tv.textColor = textColor
        tv.drawsBackground = false; tv.isRichText = false; tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true; tv.autoresizingMask = [.width]
        tv.isEditable = !isReadOnly; tv.isSelectable = true
        tv.textContainerInset = .zero; tv.textContainer?.lineFragmentPadding = 5
        sv.documentView = tv
        return sv
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? NSTextView else { return }
        tv.isEditable = !isReadOnly
        let current = tv.string
        if current != text {
            let isAtBottom = nsView.contentView.bounds.maxY >= tv.bounds.height - 50
            let sel = tv.selectedRange()
            if !current.isEmpty && text.utf8.count > current.utf8.count && text.hasPrefix(current) {
                let diff = String(text.dropFirst(current.count))
                tv.textStorage?.append(NSAttributedString(string: diff, attributes: [.font: font, .foregroundColor: textColor]))
            } else {
                tv.string = text; tv.font = font; tv.textColor = textColor
            }
            if sel.location + sel.length <= tv.string.utf16.count { tv.setSelectedRange(sel) }
            if isAtBottom { tv.scrollToEndOfDocument(nil) }
        } else {
            if tv.font != font { tv.font = font }
            if tv.textColor != textColor { tv.textColor = textColor }
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeTextEditor
        init(_ parent: NativeTextEditor) { self.parent = parent }
        public func textDidChange(_ notification: Notification) {
            if let tv = notification.object as? NSTextView { parent.text = tv.string }
        }
    }
}

extension NSFont {
    public func rounded() -> NSFont? {
        fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: pointSize) }
    }
}
