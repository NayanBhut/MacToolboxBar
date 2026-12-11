import Foundation

struct StorageCapacityExplanation: Sendable {
    let total: UInt64
    let ordinaryFree: UInt64
    let importantFree: UInt64?
    var potentiallyReclaimable: UInt64? { importantFree.map { $0 > ordinaryFree ? $0 - ordinaryFree : 0 } }
    var text: String {
        "Volume total: \(InspectionSupport.bytes(total))\nCurrently available: \(InspectionSupport.bytes(ordinaryFree))\nAvailable for important usage: \(importantFree.map(InspectionSupport.bytes) ?? "Not reported")\nAdditional availability estimated by macOS: \(potentiallyReclaimable.map(InspectionSupport.bytes) ?? "Unknown")\n\nThe additional estimate may include storage macOS can reclaim. It is not a promise that this amount can be safely deleted manually."
    }
}
@MainActor
final class DiskExplainerModule: InspectionModule {
    init() {
        super.init(id: "system.diskexplainer", title: "Disk Space Explainer", symbol: "externaldrive.badge.questionmark",
                   info: "Explain free-space estimates, APFS shared capacity and snapshots. Optionally compare a folder's logical and allocated sizes. Never deletes snapshots or files.",
                   pathPrompt: "Optional. Leave empty to explain the whole Mac's disk + snapshots. Pick a folder only if you want to see how much of that folder is real data vs APFS on-disk overhead.", collect: DiskExplainerCollector.collect)
    }
}
enum DiskExplainerCollector {
    static func snapshotDescriptions(_ plist: [String: Any]) -> [String] {
        (plist["Snapshots"] as? [[String: Any]] ?? []).map { snapshot in
            let name = snapshot["SnapshotName"] as? String ?? "Unnamed snapshot"
            let uuid = snapshot["SnapshotUUID"] as? String ?? "Unknown"
            let purgeable = (snapshot["Purgeable"] as? Bool).map { $0 ? "Yes" : "No" } ?? "Not reported"
            let size = (snapshot["SnapshotPrivateSize"] as? NSNumber).map { InspectionSupport.bytes($0.uint64Value) } ?? "Not reported by diskutil"
            return "\(name)\nUUID: \(uuid)\nPurgeable: \(purgeable)\nPrivate size: \(size)"
        }
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        let fm = FileManager.default
        let root: String
        if request.path.isEmpty { root = fm.fileExists(atPath: "/System/Volumes/Data") ? "/System/Volumes/Data" : "/" }
        else if let directory = InspectionSupport.directory(request.path) { root = directory }
        else { return InspectionReport(summary: "Choose an existing folder or clear the optional path.") }
        var report = InspectionReport(summary: "Storage explanation for \(root)")
        do {
            let values = try URL(fileURLWithPath: root).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityForOpportunisticUsageKey, .volumeNameKey])
            if let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity, total >= 0, free >= 0 {
                let capacity = StorageCapacityExplanation(total: UInt64(total), ordinaryFree: UInt64(free), importantFree: values.volumeAvailableCapacityForImportantUsage.flatMap { $0 >= 0 ? UInt64($0) : nil })
                report.summary = "\(values.volumeName ?? root): \(InspectionSupport.bytes(capacity.ordinaryFree)) available now."
                report.add("Why free-space readings can differ", capacity.text + "\nAvailable for opportunistic use: \(values.volumeAvailableCapacityForOpportunisticUsage.flatMap { $0 >= 0 ? InspectionSupport.bytes(UInt64($0)) : nil } ?? "Not reported")", expanded: true)
            } else { report.warnings.append("Volume capacity values were not reported.") }
        } catch { report.warnings.append("Capacity query failed: \(error.localizedDescription)") }
        let info = DiagnosticCommand.run("/usr/sbin/diskutil", ["info", "-plist", root])
        if info.succeeded, let properties = InspectionSupport.plist(info.output) {
            let keys = ["DeviceIdentifier", "MountPoint", "FilesystemType", "APFSContainerReference", "APFSContainerSize", "APFSContainerFree", "CapacityInUse", "VolumeUUID"]
            report.add("Volume and shared APFS container", keys.map { key in
                if let number = properties[key] as? NSNumber, ["APFSContainerSize", "APFSContainerFree", "CapacityInUse"].contains(key) { return "\(key): \(InspectionSupport.bytes(number.uint64Value))" }
                return "\(key): \(properties[key].map { String(describing: $0) } ?? "Not reported")"
            }.joined(separator: "\n"), expanded: true)
            let filesystem = properties["FilesystemType"] as? String ?? ""
            if filesystem.lowercased().contains("apfs") {
                let device = properties["DeviceIdentifier"] as? String ?? root
                let snapshots = DiagnosticCommand.run("/usr/sbin/diskutil", ["apfs", "listSnapshots", device, "-plist"], timeout: 10)
                if snapshots.succeeded, let snapshotPlist = InspectionSupport.plist(snapshots.output) {
                    let descriptions = snapshotDescriptions(snapshotPlist)
                    report.add("APFS snapshots on the selected volume", descriptions.isEmpty ? "No snapshots reported on this volume." : descriptions.joined(separator: "\n\n"), expanded: true)
                } else {
                    report.warnings.append("Snapshot inventory is unavailable for this volume.")
                    report.add("Snapshot query diagnostic", snapshots.output)
                }
                let mount = properties["MountPoint"] as? String ?? root
                report.probe("Time Machine local snapshot inventory", "/usr/bin/tmutil", ["listlocalsnapshots", mount])
                if device != "/", mount == "/System/Volumes/Data" {
                    // The sealed system volume can have snapshots separate from the data volume.
                    report.probe("Startup system-volume snapshots", "/usr/sbin/diskutil", ["apfs", "listSnapshots", "/"])
                }
            } else { report.add("Snapshot availability", "This volume is not reported as APFS. APFS-specific snapshot / container checks were skipped.") }
        } else {
            report.warnings.append("diskutil volume metadata unavailable.")
            report.add("Volume diagnostic", info.output)
        }
        if !request.path.isEmpty {
            let allocated = DiagnosticCommand.run("/usr/bin/du", ["-sk", root], timeout: 10)
            let logical = DiagnosticCommand.run("/usr/bin/du", ["-A", "-sk", root], timeout: 10)
            func measured(_ r: DiagnosticResult) -> String {
                guard r.succeeded, let first = r.output.split(whereSeparator: \.isWhitespace).first, let kb = UInt64(first) else {
                    return r.timedOut ? "Unavailable: scan timed out" : "Unavailable: \(String(r.output.prefix(250)))"
                }
                return InspectionSupport.bytes(kb * 1024)
            }
            report.add("Selected folder: logical versus allocated", "\(root)\nAllocated blocks (du -sk): \(measured(allocated))\nApparent logical size (du -A -sk): \(measured(logical))\n\nSparse files, compression, hard links and APFS clones can make these measurements differ. Neither number guarantees the space that deleting the folder would free.", expanded: true)
            if !allocated.succeeded || !logical.succeeded { report.warnings.append("At least one recursive folder scan was incomplete; no full size is inferred from partial output.") }
        }
        report.add("How to interpret these numbers", "APFS volumes can share the same container; adding their reported free space counts the same capacity repeatedly. Snapshots can retain blocks belonging to deleted files. Cloned files can share blocks, so summing folder sizes does not measure exclusive physical use. System and data volumes may have different snapshots. Snapshot sizes are left unknown when the system does not report them. No automatic cleanup or snapshot deletion is performed.")
        return report
    }
}
