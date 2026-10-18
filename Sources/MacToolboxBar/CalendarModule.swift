import AppKit
import EventKit
import Foundation
import SwiftUI

@MainActor
final class CalendarModule: Module, ObservableObject {
    let id = "calendar.next"
    let title = "Calendar & Next Meeting"
    let symbol = "calendar"
    let defaultPresets: Set<Preset> = [.general, .power]
    var menuBarTitle: String { "" }
    @Published var events: [String] = []
    @Published var status: String = ""

    private let store = EKEventStore()
    var view: AnyView { AnyView(CalendarView(module: self)) }
    func commands() -> [Command] { [] }
    func start() { load() }
    func stop() {}

    var permissionDenied: Bool {
        let s = EKEventStore.authorizationStatus(for: .event)
        return s == .denied || s == .restricted
    }

    var permissionGranted: Bool {
        let s = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            return s == .fullAccess
        } else {
            return s == .authorized
        }
    }

    func load() {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .notDetermined:
            requestAccess()
        case .denied, .restricted:
            self.status = "Calendar access denied. Allow MacToolboxBar in System Settings → Privacy & Security → Calendars."
        default:
            if permissionGranted {
                fetch()
            } else {
                self.status = "Full calendar access is required to read events."
            }
        }
    }

    private func requestAccess() {
        status = "Requesting calendar access…"
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { granted, error in
                Task { @MainActor in
                    if granted {
                        self.fetch()
                    } else {
                        let detail = error?.localizedDescription ?? "no error detail"
                        self.status = "Calendar access denied (\(detail)). Enable it in System Settings → Privacy & Security → Calendars."
                    }
                }
            }
        } else {
            store.requestAccess(to: .event) { granted, _ in
                Task { @MainActor in
                    if granted { self.fetch() }
                    else { self.status = "Calendar access denied. Enable it in System Settings → Privacy & Security → Calendars." }
                }
            }
        }
    }

    func fetch() {
        let now = Date()
        let end = now.addingTimeInterval(24 * 3600)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let found = store.events(matching: predicate)

        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short
        let dayFormatter = DateFormatter()
        dayFormatter.dateFormat = "EEE d MMM"
        let cal = Calendar.current

        // EventKit can return recurring-series masters whose start dates lie in
        // the past (while their end date spills into the future), so filter to
        // what actually happens inside the window before sorting.
        let candidates = found
            .filter { e in
                guard let start = e.startDate else { return false }
                if e.isAllDay {
                    // All-day events span 12+ h by definition — drop only ones that already ended.
                    if let eEnd = e.endDate, eEnd < now { return false }
                    return true
                }
                if start <= now, let eEnd = e.endDate, eEnd >= now {
                    // Ongoing meeting — keep only if its length is sane.
                    return eEnd.timeIntervalSince(start) <= 12 * 3600
                }
                return start >= now && start <= end
            }
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }

        var rows: [String] = []
        var seen = Set<String>()
        for e in candidates {
            guard let start = e.startDate else { continue }
            let day: String
            if cal.isDateInToday(start) { day = "Today" }
            else if cal.isDateInTomorrow(start) { day = "Tomorrow" }
            else { day = dayFormatter.string(from: start) }
            let row: String
            if e.isAllDay {
                row = "\(day) · all-day — \(e.title ?? "(untitled)")"
            } else {
                row = "\(day) · \(timeFormatter.string(from: start)) — \(e.title ?? "(untitled)")"
            }
            if seen.insert(row).inserted { rows.append(row) }
            if rows.count == 6 { break }
        }
        self.events = rows
        self.status = rows.isEmpty ? "No upcoming events in the next 24 hours." : ""
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct CalendarView: View {
    @ObservedObject var module: CalendarModule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if module.events.isEmpty {
                Text(module.status.isEmpty ? "No events" : module.status)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(module.events, id: \.self) { event in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 5, height: 5)
                        Text(event)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            HStack {
                if module.permissionDenied {
                    Button("Open Calendar Settings") { module.openPrivacySettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Spacer()
                Button("Refresh") { module.load() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}
