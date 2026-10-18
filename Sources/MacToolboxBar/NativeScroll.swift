import AppKit
import SwiftUI

/// A bounded native scroll area. The document always matches the viewport width,
/// and its height is measured again after the width or content changes.
struct NativeScroll<Content: View>: View {
    var height: CGFloat = 120
    var showsIndicators: Bool = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        NativeScrollRepresentable(showsIndicators: showsIndicators, content: content)
            .frame(height: height)
    }
}

private struct NativeScrollRepresentable<Content: View>: NSViewRepresentable {
    let showsIndicators: Bool
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> WidthFittingScrollView {
        let scroll = WidthFittingScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .automatic
        scroll.horizontalScrollElasticity = .none
        scroll.contentView.drawsBackground = false
        scroll.documentView = scroll.host
        return scroll
    }

    func updateNSView(_ scroll: WidthFittingScrollView, context: Context) {
        scroll.hasVerticalScroller = showsIndicators
        scroll.renderContent = { width in
            AnyView(content().frame(width: width, alignment: .topLeading).fixedSize(horizontal: false, vertical: true))
        }
        scroll.updateDocument()
    }
}

final class WidthFittingScrollView: NSScrollView {
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    var renderContent: ((CGFloat) -> AnyView)?
    private var lastWidth: CGFloat = -1
    private var measuring = false

    override func layout() {
        super.layout()
        if abs(contentSize.width - lastWidth) > 0.5 { updateDocument() }
    }

    func updateDocument() {
        guard !measuring, let renderContent, contentSize.width > 0 else { return }
        measuring = true
        defer { measuring = false }
        let width = contentSize.width
        lastWidth = width
        host.rootView = renderContent(width)
        host.frame.size.width = width
        host.layoutSubtreeIfNeeded()
        let documentHeight = max(host.fittingSize.height, contentSize.height)
        host.setFrameSize(NSSize(width: width, height: documentHeight))
        let origin = contentView.bounds.origin
        contentView.scroll(to: NSPoint(x: 0, y: max(0, min(origin.y, documentHeight - contentSize.height))))
        reflectScrolledClipView(contentView)
    }
}
