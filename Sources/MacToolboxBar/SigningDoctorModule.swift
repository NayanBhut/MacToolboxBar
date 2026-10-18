import CryptoKit
import CoreFoundation
import Foundation

@MainActor
final class SigningDoctorModule: InspectionModule {
    init() {
        super.init(id: "dev.signingdoctor", title: "Xcode Signing Doctor", symbol: "signature",
                   info: "Inspect an app, provisioning profile, Xcode project or workspace for signing configuration and mismatches. Reports evidence without changing signing settings.",
                   pathPrompt: "Choose a .app, .mobileprovision, .provisionprofile, .xcodeproj or .xcworkspace.", allowsFiles: true,
                   optionPrompt: "Scheme (required for workspaces; optional for projects)", collect: SigningDoctorCollector.collect)
    }
}
enum SigningDoctorCollector {
    static func wildcard(_ value: String, allowed: String) -> Bool {
        let pattern = "^" + NSRegularExpression.escapedPattern(for: allowed).replacingOccurrences(of: "\\*", with: ".*") + "$"
        return value.range(of: pattern, options: .regularExpression) != nil
    }
    static func permitted(_ value: Any, by allowed: Any) -> Bool {
        // Declining a boolean capability does not request more privilege than a
        // profile that permits it (for example get-task-allow in a release build).
        if let actual = value as? NSNumber, let limit = allowed as? NSNumber,
           CFGetTypeID(actual) == CFBooleanGetTypeID(), CFGetTypeID(limit) == CFBooleanGetTypeID() {
            return !actual.boolValue || limit.boolValue
        }
        if let actual = value as? String, let pattern = allowed as? String { return wildcard(actual, allowed: pattern) }
        if let actual = value as? [Any], let patterns = allowed as? [Any] { return actual.allSatisfy { item in patterns.contains { permitted(item, by: $0) } } }
        if let actual = value as? [String: Any], let patterns = allowed as? [String: Any] {
            return actual.allSatisfy { key, item in patterns[key].map { permitted(item, by: $0) } ?? false }
        }
        return (value as? NSObject)?.isEqual(allowed) ?? false
    }
    static func profileFindings(_ profile: [String: Any], bundleID: String?, team: String?, entitlements: [String: Any], now: Date) -> [String] {
        var findings: [String] = []
        if let expiration = profile["ExpirationDate"] as? Date, expiration <= now { findings.append("Profile expired on \(expiration.formatted()). Download or regenerate a suitable profile in Xcode / Apple Developer.") }
        let teams = profile["TeamIdentifier"] as? [String] ?? []
        if let team, !teams.isEmpty, !teams.contains(team) { findings.append("Signing team \(team) differs from profile team \(teams.joined(separator: ", ")). Select matching teams and sign again.") }
        let allowed = profile["Entitlements"] as? [String: Any] ?? [:]
        if let bundleID, let prefix = (profile["ApplicationIdentifierPrefix"] as? [String])?.first,
           let pattern = (allowed["application-identifier"] ?? allowed["com.apple.application-identifier"]) as? String,
           !wildcard(prefix + "." + bundleID, allowed: pattern) {
            findings.append("Bundle ID \(bundleID) does not match profile app identifier \(pattern). Use a matching profile or correct the bundle ID.")
        }
        // Only compare keys explicitly constrained by this profile. A macOS profile need not
        // authorize unrestricted entitlements such as com.apple.security.app-sandbox.
        for key in entitlements.keys.sorted() {
            if let constraint = allowed[key], let actual = entitlements[key], !permitted(actual, by: constraint) {
                findings.append("Entitlement \(key) is outside the profile's allowed value. Align the capability / entitlement and profile, then sign again.")
            }
        }
        return findings
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        let path = request.path
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return InspectionReport(summary: "Choose an existing app, provisioning profile, project or workspace.") }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        guard ["app", "mobileprovision", "provisionprofile", "xcodeproj", "xcworkspace"].contains(ext) else {
            return InspectionReport(summary: "Unsupported input. Choose an app, provisioning profile or Xcode project / workspace.")
        }
        var report = InspectionReport(summary: "Signing inspection: \((path as NSString).lastPathComponent)")
        let identities = report.probe("Usable local signing identities", "/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"])
        if ext == "xcodeproj" || ext == "xcworkspace" {
            if ext == "xcworkspace" && request.option.trimmingCharacters(in: .whitespaces).isEmpty {
                report.warnings.append("Enter a scheme for this workspace, then Inspect again. No scheme is selected automatically.")
                return report
            }
            var args = [ext == "xcodeproj" ? "-project" : "-workspace", path, "-quiet", "-showBuildSettings", "-json", "-disableAutomaticPackageResolution", "-skipPackageUpdates"]
            if !request.option.isEmpty { args += ["-scheme", request.option] }
            let settings = DiagnosticCommand.run("/usr/bin/xcodebuild", args, timeout: 25)
            var decoded: [[String: Any]]?
            if let start = settings.output.firstIndex(of: "["), let end = settings.output.lastIndex(of: "]") {
                decoded = (try? JSONSerialization.jsonObject(with: Data(settings.output[start...end].utf8))) as? [[String: Any]]
            }
            if settings.succeeded, let decoded {
                let keys = ["PRODUCT_BUNDLE_IDENTIFIER", "DEVELOPMENT_TEAM", "CODE_SIGN_STYLE", "CODE_SIGN_IDENTITY", "PROVISIONING_PROFILE_SPECIFIER", "CODE_SIGN_ENTITLEMENTS", "SDKROOT", "CONFIGURATION"]
                for (index, target) in decoded.enumerated() {
                    let values = target["buildSettings"] as? [String: Any] ?? [:]
                    report.add("Target \(index + 1): \(target["target"] as? String ?? "Unknown")", keys.map { "\($0): \(values[$0].map { String(describing: $0) } ?? "Not set")" }.joined(separator: "\n"), expanded: true)
                    if (values["DEVELOPMENT_TEAM"] as? String ?? "").isEmpty { report.warnings.append("\(target["target"] as? String ?? "Target"): no development team in the resolved build settings. This may be intentional for unsigned targets.") }
                }
                report.add("Project check scope", "Configuration was resolved without building or allowing automatic package resolution. Inspect a built .app for its actual signature and embedded profile. A successful settings query does not prove an app can be signed.")
            } else {
                report.warnings.append("Build settings could not be resolved. Packages may need prior resolution, or the project may require a scheme.")
                report.add("xcodebuild diagnostic", settings.output)
            }
            return report
        }
        var bundleID: String?
        var team: String?
        var actual: [String: Any] = [:]
        var profilePath = path
        if ext == "app" {
            bundleID = Bundle(path: path)?.bundleIdentifier
            report.add("Application", "Path: \(path)\nBundle ID: \(bundleID ?? "Unavailable")", expanded: true)
            let display = report.probe("Actual signature", "/usr/bin/codesign", ["-dv", "--verbose=4", path])
            team = display.output.components(separatedBy: .newlines).first { $0.hasPrefix("TeamIdentifier=") }.map { String($0.dropFirst("TeamIdentifier=".count)) }
            if team == "not set" { team = nil }
            let verify = report.probe("Signature verification", "/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=2", path], timeout: 12)
            if !verify.succeeded { report.warnings.append("App signature verification failed. Rebuild / sign the app before distributing it; this tool does not repair signatures.") }
            let signed = DiagnosticCommand.run("/usr/bin/codesign", ["-d", "--entitlements", ":-", "--xml", path])
            if signed.succeeded { actual = InspectionSupport.plist(signed.output) ?? [:] }
            report.add("Signed entitlement names", actual.isEmpty ? "No readable signed entitlements." : actual.keys.sorted().joined(separator: "\n"))
            let candidates = [path + "/embedded.mobileprovision", path + "/Contents/embedded.provisionprofile", path + "/embedded.provisionprofile"]
            guard let embedded = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                report.add("Provisioning profile", "No embedded profile found. Some macOS signing / distribution types do not require an embedded provisioning profile. Team / entitlement matching against a profile was not performed.")
                return report
            }
            profilePath = embedded
        }
        let decoded = DiagnosticCommand.run("/usr/bin/security", ["cms", "-D", "-i", profilePath])
        guard decoded.succeeded, let profile = InspectionSupport.plist(decoded.output) else {
            report.warnings.append("Provisioning profile could not be decoded.")
            report.add("Profile decoder output", decoded.output)
            return report
        }
        let expiration = (profile["ExpirationDate"] as? Date)?.formatted() ?? "Unknown"
        report.add("Provisioning profile", "Name: \(profile["Name"] as? String ?? "Unknown")\nUUID: \(profile["UUID"] as? String ?? "Unknown")\nTeam: \((profile["TeamIdentifier"] as? [String] ?? []).joined(separator: ", "))\nExpires: \(expiration)\nDevices: \((profile["ProvisionedDevices"] as? [String])?.count ?? 0)\nPath: \(profilePath)", expanded: true)
        report.warnings += profileFindings(profile, bundleID: bundleID, team: team, entitlements: actual, now: Date())
        if let certificates = profile["DeveloperCertificates"] as? [Data] {
            let lines = certificates.map { data -> String in
                let fingerprint = Insecure.SHA1.hash(data: data).map { String(format: "%02X", $0) }.joined()
                let matching = identities.succeeded && identities.output.uppercased().contains(fingerprint)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cer")
                defer { try? FileManager.default.removeItem(at: file) }
                var certificate = "Certificate validity unavailable."
                do {
                    try data.write(to: file, options: .atomic)
                    let result = DiagnosticCommand.run("/usr/bin/openssl", ["x509", "-inform", "DER", "-in", file.path, "-noout", "-subject", "-enddate"])
                    if result.succeeded {
                        certificate = result.output
                        if let raw = result.output.components(separatedBy: .newlines).first(where: { $0.hasPrefix("notAfter=") }) {
                            let formatter = DateFormatter()
                            formatter.locale = Locale(identifier: "en_US_POSIX")
                            formatter.dateFormat = "MMM d HH:mm:ss yyyy zzz"
                            let value = raw.dropFirst("notAfter=".count).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                            if let expiry = formatter.date(from: value), expiry <= Date() { report.warnings.append("Profile certificate \(fingerprint.prefix(12)) has expired. Renew the identity and use a suitable profile for new signing operations.") }
                        }
                    }
                } catch { certificate = "Certificate inspection unavailable: \(error.localizedDescription)" }
                return "Certificate SHA-1: \(fingerprint)\n\(certificate)\nLocal usable identity: \(identities.succeeded ? (matching ? "Found" : "Not found; import the matching signing identity if local signing is needed") : "Unknown; identity query failed")"
            }
            report.add("Profile certificate / private-key availability", lines.joined(separator: "\n\n"))
        }
        report.add("Check limits", "This is a local consistency check, not an App Store submission or online revocation check. Device eligibility, distribution rules and capabilities absent from the profile still require validation for the intended destination. Private keys and profile device identifiers are not included in this report.")
        return report
    }
}
