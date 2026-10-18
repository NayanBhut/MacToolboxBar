import AppKit
import SwiftUI

/// AppKit has no per-view period-substitution switch. Handle ordinary spaces
/// directly so the input context cannot replace two spaces with a period.
/// Keep composed input and modifier shortcuts on AppKit's normal input path.
final class LiteralTextView: NSTextView {
    override func keyDown(with event: NSEvent) {
        if event.characters == " ",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           !hasMarkedText() {
            insertText(" ", replacementRange: selectedRange())
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Exact text entry for data tools: no smart quotes, periods, dashes or spelling
/// replacements. Standard system text editing can silently change CSV and code.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true
    var label = "Plain text input"
    static func makeTextView() -> NSTextView {
        let view = LiteralTextView()
        view.isRichText = false; view.importsGraphics = false; view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.enabledTextCheckingTypes = 0
        view.isGrammarCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        view.textColor = .labelColor; view.backgroundColor = .textBackgroundColor
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        return view
    }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        let view = Self.makeTextView()
        view.delegate = context.coordinator
        view.setAccessibilityLabel(label)
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
        view.isEditable = editable
        view.setAccessibilityLabel(label)
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainTextEditor
        init(_ parent: PlainTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}
