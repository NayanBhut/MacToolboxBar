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
