import AppKit
import SwiftUI

@MainActor
final class PaletteWindowController {
    static let shared = PaletteWindowController()
    private var window: NSWindow?
    private let state = AppState.shared

    func show() {
        if window == nil { create() }
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func hide() { window?.orderOut(nil) }

    var isVisible: Bool { window?.isVisible == true }

    private func create() {
        let view = CommandPaletteView().environmentObject(state)
        let hosting = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: hosting)
        w.title = "Command Palette"
        w.styleMask = [.titled, .closable, .resizable]
        w.setContentSize(NSSize(width: 420, height: 360))
        w.isReleasedWhenClosed = false
        w.level = .floating
        window = w
    }
}

struct CommandPaletteView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Text("Command Palette").font(.headline)
            TextField("Search commands...", text: $state.commandQuery)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(state.filteredCommands(state.commandQuery)) { cmd in
                        Button(cmd.title) {
                            cmd.action()
                            state.commandQuery = ""
                            PaletteWindowController.shared.hide()
                        }
                        .buttonStyle(.borderless)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Button("Close") { PaletteWindowController.shared.hide() }
                .buttonStyle(.bordered)
        }
        .padding(16)
        .onAppear { focused = true }
    }
}

@MainActor
final class PaletteHotkeyManager {
    static let shared = PaletteHotkeyManager()
    private var globalMonitor: Any?
    private var localMonitor: Any?

    func start() {
        let handler: (NSEvent) -> Void = { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == [.command, .shift], event.keyCode == 49 {
                PaletteWindowController.shared.show()
            }
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == [.command, .shift], event.keyCode == 49 {
                PaletteWindowController.shared.show()
                return nil
            }
            return event
        }
    }

    func stop() {
        if let gm = globalMonitor { NSEvent.removeMonitor(gm) }
        if let lm = localMonitor { NSEvent.removeMonitor(lm) }
        globalMonitor = nil
        localMonitor = nil
    }
}
