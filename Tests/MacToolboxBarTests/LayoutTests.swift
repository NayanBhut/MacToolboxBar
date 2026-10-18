import AppKit
import SwiftUI
import Testing
@testable import MacToolboxBar

@Test @MainActor func narrowWindowsKeepToolsFullWidth() {
    let modules: [any Module] = [KeepAwakeModule(), MenuBarClockModule(), UnitConverterModule()]
    let rows = ModuleCardLayout.rows(modules, availableWidth: 492)
    #expect(rows.count == 3)
    #expect(rows.allSatisfy { $0.modules.count == 1 })
}

@Test @MainActor func wideWindowsPairCardsOnlyWhenBothFit() {
    let modules: [any Module] = [KeepAwakeModule(), MenuBarClockModule(), UnitConverterModule()]
    #expect(ModuleCardLayout.rows(modules, availableWidth: 729).count == 3)
    let rows = ModuleCardLayout.rows(modules, availableWidth: 730)
    #expect(rows.count == 2)
    #expect(rows[0].modules.count == 2)
    #expect(rows[1].modules.count == 1)
}

@Test func actionRowsWrapWithoutOverlappingOrClipping() {
    let sizes = [CGSize(width: 110, height: 24), CGSize(width: 130, height: 28), CGSize(width: 120, height: 24)]
    let result = FlowLayout.arrange(sizes, width: 250, spacing: 8)
    #expect(result.positions[0] == .zero)
    #expect(result.positions[1] == CGPoint(x: 118, y: 0))
    #expect(result.positions[2] == CGPoint(x: 0, y: 36))
    #expect(result.size.height == 60)
    for index in sizes.indices { #expect(result.positions[index].x + result.sizes[index].width <= 250) }
}

@Test @MainActor func scrollDocumentReflowsWhenViewportChanges() {
    let scroll = WidthFittingScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
    scroll.documentView = scroll.host
    scroll.renderContent = { width in
        AnyView(Text(String(repeating: "Long text that must remain readable. ", count: 20))
            .frame(width: width, alignment: .topLeading).fixedSize(horizontal: false, vertical: true))
    }
    scroll.updateDocument()
    let narrowHeight = scroll.host.frame.height
    #expect(narrowHeight > 120)
    #expect(abs(scroll.host.frame.width - scroll.contentSize.width) < 1)
    scroll.setFrameSize(NSSize(width: 460, height: 120))
    scroll.layoutSubtreeIfNeeded()
    scroll.updateDocument()
    #expect(scroll.host.frame.height < narrowHeight)
    #expect(abs(scroll.host.frame.width - scroll.contentSize.width) < 1)
}
