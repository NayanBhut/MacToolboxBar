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
