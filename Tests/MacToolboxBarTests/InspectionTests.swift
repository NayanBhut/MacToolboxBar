import Foundation
import Testing
@testable import MacToolboxBar

@Test func projectOwnershipRespectsFolderBoundariesAndExcludesInspector() {
    let rows = ProjectResourceCollector.processes("10 1 1024 2 /bin/server\n11 10 2048 3 /bin/worker\n12 1 300 0 /bin/other\n20 1 400 0 /bin/inspector\n21 20 500 0 /bin/ps")
    let dirs = ProjectResourceCollector.workingDirectories("p10\nn/Projects/App/src\np12\nn/Projects/AppOther\np20\nn/Projects/App")
    let owners = ProjectResourceCollector.owners(rows, directories: dirs, root: "/Projects/App", exclude: 20)
    #expect(Set(owners.keys) == [10, 11])
    #expect(rows[0].bytes == 1_048_576)
}

@Test func invalidProjectPathDoesNotStartAScan() {
    let report = ProjectResourceCollector.collect(InspectionRequest())
    #expect(report.summary.contains("Choose an existing"))
    #expect(report.sections.isEmpty)
}

@Test func signingWildcardsAreAnchoredAndEscapeDots() {
    #expect(SigningDoctorCollector.wildcard("TEAM.com.example.app", allowed: "TEAM.com.example.*"))
    #expect(!SigningDoctorCollector.wildcard("TEAMxcomxexample.app", allowed: "TEAM.com.example.*"))
    #expect(!SigningDoctorCollector.wildcard("prefixTEAM.com.example.app", allowed: "TEAM.com.example.*"))
    #expect(SigningDoctorCollector.permitted(["group.one"], by: ["group.*"]))
    #expect(!SigningDoctorCollector.permitted(["group.two"], by: ["group.one"]))
}

@Test func signingReportsExpirationTeamAndEntitlementMismatches() {
    let profile: [String: Any] = ["ExpirationDate": Date(timeIntervalSince1970: 1), "TeamIdentifier": ["TEAM"], "ApplicationIdentifierPrefix": ["PREFIX"], "Entitlements": ["application-identifier": "PREFIX.com.example.*", "get-task-allow": false]]
    let warnings = SigningDoctorCollector.profileFindings(profile, bundleID: "com.other.app", team: "OTHER", entitlements: ["get-task-allow": true], now: Date())
    #expect(warnings.count == 4)
}

@Test func snapshotDiffDoesNotTreatUnavailableCategoriesAsRemoved() {
    let old = SystemInspectionSnapshot(version: 1, date: Date(), scope: "system", categories: ["DNS": ["a": "1"], "Ports": ["server": "Listening"]])
    let new = SystemInspectionSnapshot(version: 1, date: Date(), scope: "system", categories: ["DNS": ["a": "2", "b": "3"]])
    let result = ChangeInspectorCollector.compare(old, new)
    #expect(result.count == 2)
    #expect(result.unavailable.count == 1)
    #expect(!result.lines.contains { $0.contains("Removed") })
}

@Test func snapshotDiffIgnoresCollectionTimeAndReportsFolderGrowth() {
    let old = SystemInspectionSnapshot(version: 1, date: .distantPast, scope: "/project", categories: ["Build-folder bytes": [".build": "1024"]])
    let same = SystemInspectionSnapshot(version: 1, date: Date(), scope: "/project", categories: old.categories)
    #expect(ChangeInspectorCollector.compare(old, same).count == 0)
    let grown = SystemInspectionSnapshot(version: 1, date: Date(), scope: "/project", categories: ["Build-folder bytes": [".build": "2048"]])
    #expect(ChangeInspectorCollector.compare(old, grown).count == 1)
    #expect(ChangeInspectorCollector.compare(old, grown).lines.first?.contains("+") == true)
}

@Test func executableResolutionPreservesSearchOrderAndDeduplicatesPaths() {
    let paths = EnvironmentInspectorCollector.candidates("node", paths: ["/a", "/b", "/a"], executable: { _ in true })
    #expect(paths == ["/a/node", "/b/node"])
}

@Test func shellParserIgnoresStartupNoiseAndKeepsOnlyAllowlistedMarkers() {
    let value = EnvironmentInspectorCollector.parseShell("welcome\n__MTB_PATH__=/one:/two\n__MTB_CMD__=node\t/one/node\n__MTB_CMD__=docker\t\nother output")
    #expect(value.path == "/one:/two")
    #expect(value.resolved == ["node": "/one/node"])
}

@Test func powerLogFilteringHonorsOffsetsAndTimeWindow() {
    let lines = "2026-10-18 12:00:00 +0000 Sleep Entering Sleep\n2026-10-18 13:00:00 +0000 Wake Wake reason: RTC\n2026-10-18 14:00:00 +0000 Assertions irrelevant\nmalformed"
    let cutoff = ISO8601DateFormatter().date(from: "2026-10-18T12:30:00Z")!
    let result = SleepDetectiveCollector.logEvents(lines, since: cutoff)
    #expect(result.count == 1)
    #expect(result[0].1.contains("Wake reason"))
}

@Test func batteryIntervalsRequirePairedSleepAndWake() {
    let reading = SleepBatteryReading(percent: 70, source: "Battery Power")
    let events = [RecordedPowerEvent(date: Date(timeIntervalSince1970: 1), kind: "Inspection", battery: reading), RecordedPowerEvent(date: Date(timeIntervalSince1970: 2), kind: "Wake", battery: reading)]
    #expect(SleepDetectiveCollector.sleepIntervals(events).isEmpty)
    let paired = [RecordedPowerEvent(date: Date(timeIntervalSince1970: 1), kind: "Sleep", battery: reading)] + events
    #expect(SleepDetectiveCollector.sleepIntervals(paired).count == 1)
}

@Test func storageEstimatesNeverProduceNegativeReclaimableSpace() {
    let capacity = StorageCapacityExplanation(total: 1000, ordinaryFree: 500, importantFree: 300)
    #expect(capacity.potentiallyReclaimable == 0)
    #expect(StorageCapacityExplanation(total: 1000, ordinaryFree: 500, importantFree: nil).potentiallyReclaimable == nil)
}

@Test func snapshotsDoNotInventMissingSizesOrPurgeability() {
    let text = DiskExplainerCollector.snapshotDescriptions(["Snapshots": [["SnapshotName": "test", "SnapshotUUID": "123"]]])
    #expect(text.count == 1)
    #expect(text[0].contains("Private size: Not reported"))
    #expect(text[0].contains("Purgeable: Not reported"))
}

@Test func audioUnknownActivityIsNotHiddenAsIdle() {
    let active = AudioClientReading(pid: 1, name: "Active", bundle: "a", input: false, output: true, inputDevices: [], outputDevices: [])
    let idle = AudioClientReading(pid: 2, name: "Idle", bundle: "b", input: false, output: false, inputDevices: [], outputDevices: [])
    let unknown = AudioClientReading(pid: 3, name: "Unknown", bundle: "c", input: nil, output: nil, inputDevices: [], outputDevices: [])
    #expect(AudioSourceCollector.visible([idle, unknown, active], includeInactive: false).map(\.pid) == [1, 3])
    #expect(AudioSourceCollector.visible([idle, unknown, active], includeInactive: true).count == 3)
    #expect(unknown.text.contains("Unavailable"))
}

@Test func decliningAProfileBooleanCapabilityIsPermitted() {
    #expect(SigningDoctorCollector.permitted(false, by: true))
    #expect(!SigningDoctorCollector.permitted(true, by: false))
    #expect(!SigningDoctorCollector.permitted(2, by: 1))
}

@MainActor private final class LifecycleInspection: InspectionModule {
    var stops = 0
    init() {
        super.init(id: "test", title: "Test", symbol: "checkmark", info: "", collect: { request in
            if request.option == "slow" { Thread.sleep(forTimeInterval: 0.1) }
            return InspectionReport(summary: request.option)
        })
    }
    override func stop() { stops += 1; super.stop() }
}

@Test @MainActor func refreshDoesNotDisableLifecycleMonitoringOrPublishStaleReports() async throws {
    let module = LifecycleInspection()
    module.option = "slow"
    module.inspect()
    module.option = "latest"
    module.inspect()
    try await Task.sleep(for: .milliseconds(300))
    #expect(module.stops == 0)
    #expect(module.report?.summary == "latest")
    #expect(!module.running)
    module.stop()
    #expect(module.stops == 1)
}
