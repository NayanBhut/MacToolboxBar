import AppKit
import SwiftUI

/// AppKit-backed vertical scroll container.
///
/// SwiftUI's nested `ScrollView`s routinely swallow trackpad/wheel events when
/// they live inside another scroll view (exactly the case on this panel), which
/// made section lists unscrollable. `NSScrollView` handles scroll events
/// natively and reliably, so sections that need their own scroll area use this.
///
/// Scroll indicators stay hidden by default; the wheel/trackpad still scrolls.
struct NativeScroll<Content: View>: NSViewRepresentable {
    var height: CGFloat = 120
    var showsIndicators: Bool = false
    @ViewBuilder var content: () -> Content

    final class Coordinator {
        var host: NSHostingView<AnyView>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = showsIndicators
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .automatic
        scroll.horizontalScrollElasticity = .none
        scroll.contentView.drawsBackground = false

        let host = NSHostingView(rootView: AnyView(content()))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width]
        scroll.documentView = host
        context.coordinator.host = host
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let host = context.coordinator.host else { return }
        host.rootView = AnyView(content())

        let clip = scroll.contentSize
        let width = max(clip.width, 1)
        let fitting = host.fittingSize
        host.frame = NSRect(x: 0, y: 0, width: width, height: max(fitting.height, clip.height))

        scroll.hasVerticalScroller = showsIndicators
    }
}
