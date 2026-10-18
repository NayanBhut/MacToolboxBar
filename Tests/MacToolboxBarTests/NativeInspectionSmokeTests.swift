import Foundation
import Testing
@testable import MacToolboxBar

// Opt-in checks against real macOS services. Ordinary test runs use deterministic fixtures.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MACTOOLBOX_NATIVE_SMOKE"] == "1"))
func nativeInspectionSmoke() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let project = ProjectResourceCollector.collect(InspectionRequest(path: root.path))
    #expect(project.sections.contains { $0.title == "Project processes" })
    #expect(project.sections.contains { $0.title == "Git state" })
    print("Project Resource Map: \(project.sections.count) sections, \(project.warnings.count) notices")
    let startup = StartupInspectorCollector.collect(InspectionRequest())
    #expect(startup.sections.contains { $0.title == "Scope and interpretation" })
    print("Startup Inspector: \(startup.summary), \(startup.warnings.count) notices")

    let signing = SigningDoctorCollector.collect(InspectionRequest(path: root.appendingPathComponent("MacToolboxBar.app").path))
    #expect(signing.sections.contains { $0.title == "Actual signature" })
    #expect(signing.sections.contains { $0.title == "Signature verification" })
    print("Signing Doctor: \(signing.sections.count) sections, \(signing.warnings.count) notices")

    let (snapshot, _) = ChangeInspectorCollector.sample(scope: "system")
    #expect(snapshot.categories["DNS servers"] != nil)
    #expect(snapshot.categories["Proxy settings"] != nil)
    let decoded = try JSONDecoder().decode(SystemInspectionSnapshot.self, from: JSONEncoder().encode(snapshot))
    #expect(ChangeInspectorCollector.compare(snapshot, decoded).count == 0)
    print("What Changed: \(snapshot.categories.count) live snapshot categories")

    let environment = EnvironmentInspectorCollector.collect(InspectionRequest(option: "/bin/zsh"))
    #expect(environment.sections.contains { $0.title == "Executable resolution" })
    #expect(!environment.warnings.contains { $0.contains("Login shell inspection failed") })
    print("Environment Inspector: \(environment.sections.count) sections, \(environment.warnings.count) notices")

    let sleep = SleepDetectiveCollector.collect(InspectionRequest(option: "24"))
    #expect(sleep.sections.contains { $0.title == "Battery now" })
    #expect(sleep.sections.contains { $0.title == "Current process sleep blockers" })
    print("Sleep Detective: \(sleep.sections.count) sections, \(sleep.warnings.count) notices")

    let disk = DiskExplainerCollector.collect(InspectionRequest())
    #expect(disk.sections.contains { $0.title == "Why free-space readings can differ" })
    #expect(disk.sections.contains { $0.title == "Volume and shared APFS container" })
    print("Disk Explainer: \(disk.sections.count) sections, \(disk.warnings.count) notices")

    if #available(macOS 14.2, *) {
        let audio = AudioSourceCollector.collect(InspectionRequest(includeInactive: true))
        #expect(audio.sections.contains { $0.title == "Default audio devices" })
        print("Audio Source Finder: \(audio.sections.count) sections, \(audio.warnings.count) notices")
    }
}
