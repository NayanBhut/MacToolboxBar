import AppKit
import Foundation
import SwiftUI

@MainActor
final class WindowManagerModule: Module, ObservableObject {
    let id = "window.manager"
    let title = "Window Manager"
    let symbol = "rectangle.split.3x3"
    let defaultPresets: Set<Preset> = [.power, .developer]
    var menuBarTitle: String { "" }
    @Published var status: String = ""

    var view: AnyView { AnyView(WindowManagerView(module: self)) }
    func commands() -> [Command] { [] }
    func start() {}
    func stop() {}

    func arrangeLeft() { arrange(fraction: 0.5, left: true) }
    func arrangeRight() { arrange(fraction: 0.5, left: false) }
    func arrangeFull() { arrange(fraction: 1.0, left: true) }

    private func arrange(fraction: CGFloat, left: Bool) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let width = fraction == 1 ? frame.width : frame.width * fraction
        let x = left ? frame.minX : frame.maxX - width
        let script = """
        tell application "System Events"
          set frontApp to first application process whose frontmost is true
          tell frontApp
            try
              set position of window 1 to {\(Int(x)), \(Int(frame.minY))}
              set size of window 1 to {\(Int(width)), \(Int(frame.height))}
            end try
          end tell
        end tell
        """
        runAppleScript(script)
    }

    private func runAppleScript(_ src: String) {
        status = "Arranging…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = Process()
            p.launchPath = "/usr/bin/osascript"
            p.arguments = ["-e", src]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async { self?.status = "Error: \(error.localizedDescription)" }
                return
            }
            let ok = p.terminationStatus == 0
            DispatchQueue.main.async {
                self?.status = ok ? "Window arranged." : "Arrange failed (enable Accessibility for Mac Toolbox)."
            }
        }
    }
}

struct WindowManagerView: View {
    @ObservedObject var module: WindowManagerModule
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout {
                Button("Left Half") { module.arrangeLeft() }
                Button("Right Half") { module.arrangeRight() }
                Button("Full") { module.arrangeFull() }
            }
            .buttonStyle(.bordered)
            if !module.status.isEmpty { Text(module.status).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
