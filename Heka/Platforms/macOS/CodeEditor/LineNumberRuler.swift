#if os(macOS)
import AppKit

final class LineNumberRuler: NSRulerView {
    private let buffer: EditorBuffer
    private let numberColor = NSColor.secondaryLabelColor

    init(scrollView: NSScrollView, textView: CodeTextView, buffer: EditorBuffer) {
        self.buffer = buffer
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = clientView as? CodeTextView, let layoutManager = textView.layoutManager,
              let container = textView.textContainer, let scrollView else { return }
        let index = buffer.lineIndex()
        let font = NSFont.monospacedDigitSystemFont(ofSize: max(9, (textView.font?.pointSize ?? 12) - 1), weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: numberColor]
        let width = CGFloat(String(index.count).count) * font.maximumAdvancement.width + 16
        if abs(ruleThickness - max(36, width)) > 0.5 { ruleThickness = max(36, width) }
        let visible = scrollView.contentView.bounds
        let glyphs = layoutManager.glyphRange(forBoundingRect: NSRect(x: 0, y: visible.minY - textView.textContainerOrigin.y,
                                                                      width: container.size.width, height: visible.height), in: container)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
            let location = layoutManager.characterIndexForGlyph(at: range.location)
            self.draw(index.line(at: location), in: fragment, visible: visible, textView: textView, attributes: attributes)
        }
        let extra = layoutManager.extraLineFragmentRect
        if extra != .zero, extra.maxY >= visible.minY - textView.textContainerOrigin.y {
            draw(index.count, in: extra, visible: visible, textView: textView, attributes: attributes)
        }
    }

    private func draw(_ line: Int, in fragment: NSRect, visible: NSRect, textView: NSTextView, attributes: [NSAttributedString.Key: Any]) {
        let label = String(line) as NSString
        let size = label.size(withAttributes: attributes)
        let y = fragment.minY + textView.textContainerOrigin.y - visible.minY + (fragment.height - size.height) / 2
        label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y), withAttributes: attributes)
    }
}
#endif
