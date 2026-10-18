import ApplicationServices
import Foundation

struct BrowserReportedMemory: Sendable {
    let bytes: UInt64
    let displayedValue: String
}
struct BrowserMemoryLabels: Sendable {
    var readings: [String: BrowserReportedMemory] = [:]
    var message: String
}

/// Reads browser chrome only. Never enters a web area's accessibility subtree,
/// activates a tab, or infers a tab's RAM from the browser's total RSS.
enum BrowserTabMemoryReader {
    static func parse(_ label: String) -> (title: String, memory: BrowserReportedMemory)? {
        guard let marker = label.range(of: " - Memory usage - ", options: .backwards) else { return nil }
        let value = String(label[marker.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let pieces = value.split(separator: " ")
        guard pieces.count == 2, let number = Double(pieces[0]), number.isFinite, number >= 0,
              let scale = ["B": 1.0, "KB": 1_000.0, "MB": 1_000_000.0, "GB": 1_000_000_000.0][String(pieces[1])],
              number * scale < Double(UInt64.max) else { return nil }
        let title = String(label[..<marker.lowerBound])
        guard !title.isEmpty else { return nil }
        return (title, BrowserReportedMemory(bytes: UInt64(number * scale), displayedValue: value))
    }
    static func match(_ labels: [String], tabs: [BrowserTabItem], browser: String) -> [String: BrowserReportedMemory] {
        let groups = Dictionary(grouping: tabs.filter { $0.browser == browser }, by: \.title)
        let readings = Dictionary(grouping: labels.compactMap(parse), by: \.title)
        var result: [String: BrowserReportedMemory] = [:]
        for (title, values) in readings {
            guard values.count == 1, let matches = groups[title], matches.count == 1, let tab = matches.first else { continue }
            result[tab.id] = values[0].memory
        }
        return result
    }
    static func read(tabs: [BrowserTabItem], pids: [String: Int32]) -> BrowserMemoryLabels {
        guard AXIsProcessTrusted() else {
            return BrowserMemoryLabels(message: "Allow Mac Toolbox in System Settings → Privacy & Security → Accessibility to read browser-displayed tab memory. No permission request is made automatically.")
        }
        var result = BrowserMemoryLabels(message: "")
        for browser in ["chrome", "brave"] {
            guard let pid = pids[browser], !Task.isCancelled else { continue }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
                  let roots = windows as? [AXUIElement] else { continue }
            var labels: [String] = []
            var remaining = 2000
            let deadline = Date().addingTimeInterval(4)
            func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
                return value
            }
            func walk(_ element: AXUIElement, depth: Int) {
                guard remaining > 0, depth < 24, Date() < deadline, !Task.isCancelled else { return }
                remaining -= 1
                let role = attribute(element, kAXRoleAttribute) as? String ?? ""
                guard role != "AXWebArea", role != kAXMenuBarRole else { return }
                if ["AXRadioButton", "AXTab", "AXTabButton"].contains(role) {
                    for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
                        if let text = attribute(element, key) as? String, parse(text) != nil { labels.append(text); break }
                    }
                }
                if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                    for child in children { walk(child, depth: depth + 1) }
                }
            }
            for root in roots { walk(root, depth: 0) }
            result.readings.merge(match(labels, tabs: tabs, browser: browser), uniquingKeysWith: { first, _ in first })
        }
        result.message = "Read \(result.readings.count) unambiguous browser tab-memory label(s). These are browser-displayed, rounded values and may be cached. Tabs without exposed readings or with duplicate titles remain unavailable. English Chrome / Brave labels are supported; Safari is not."
        return result
    }
}
