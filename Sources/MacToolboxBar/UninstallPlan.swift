import Darwin
import Foundation

struct FileIdentity: Sendable, Equatable {
    let device: Int32
    let inode: UInt64
    static func read(_ path: String) -> Self? {
        var value = stat()
        guard lstat(path, &value) == 0, value.st_mode & S_IFMT != S_IFLNK else { return nil }
        return Self(device: value.st_dev, inode: value.st_ino)
    }
}
struct UninstallCandidate: Identifiable, Sendable {
    let path: String
    let identity: FileIdentity
    let bytes: UInt64?
    var id: String { path }
}
struct TrashedAppItem: Sendable {
    let original: String
    let trash: String
    let identity: FileIdentity
}
struct TrashOperationResult: Sendable {
    var items: [TrashedAppItem] = []
    var errors: [String] = []
}
enum UninstallPlan {
    static func paths(appPath: String, bundleID: String?, home: String) -> [String] {
        var paths = [appPath]
        guard let id = bundleID, id.count < 256, id.contains("."),
              id.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }),
              id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else { return paths }
        paths += ["Caches/" + id, "Preferences/" + id + ".plist", "Application Support/" + id,
                  "Saved Application State/" + id + ".savedState", "WebKit/" + id].map { home + "/Library/" + $0 }
        return paths
    }
    static func collect(appPath: String) -> [UninstallCandidate] {
        guard appPath.hasSuffix(".app"), FileIdentity.read(appPath) != nil else { return [] }
        return paths(appPath: appPath, bundleID: Bundle(path: appPath)?.bundleIdentifier, home: NSHomeDirectory()).compactMap { path in
            guard !Task.isCancelled, let identity = FileIdentity.read(path) else { return nil }
            return UninstallCandidate(path: path, identity: identity, bytes: InspectionSupport.allocatedSize(path).0)
        }
    }
    static func trash(_ candidates: [UninstallCandidate]) -> TrashOperationResult {
        var result = TrashOperationResult()
        for candidate in candidates {
            guard FileIdentity.read(candidate.path) == candidate.identity else {
                result.errors.append("Changed or unavailable; skipped: " + candidate.path); continue
            }
            do {
                var destination: NSURL?
                try FileManager.default.trashItem(at: URL(fileURLWithPath: candidate.path), resultingItemURL: &destination)
                if let destination, let identity = FileIdentity.read(destination.path ?? "") {
                    result.items.append(TrashedAppItem(original: candidate.path, trash: destination.path ?? "", identity: identity))
                } else { result.errors.append("Moved to Trash; use Finder to restore: " + candidate.path) }
            } catch { result.errors.append(candidate.path + ": " + error.localizedDescription) }
        }
        return result
    }
    static func restore(_ items: [TrashedAppItem]) -> TrashOperationResult {
        var result = TrashOperationResult()
        for item in items {
            var existing = stat()
            guard lstat(item.original, &existing) != 0, errno == ENOENT, FileIdentity.read(item.trash) == item.identity else {
                result.items.append(item); result.errors.append("Original exists or Trash item changed; skipped: " + item.original); continue
            }
            do { try FileManager.default.moveItem(atPath: item.trash, toPath: item.original) }
            catch { result.items.append(item); result.errors.append(item.original + ": " + error.localizedDescription) }
        }
        return result
    }
}
