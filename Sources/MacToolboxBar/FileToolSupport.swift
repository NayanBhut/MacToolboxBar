import AppKit
import Darwin
import Foundation

struct FileToolError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

@MainActor
final class ToolJob<Value: Sendable>: ObservableObject {
    @Published var result: Value?
    @Published var running = false
    @Published var status = "Ready."
    private var task: Task<Void, Never>?
    private var worker: Task<Value, Error>?
    private var generation = 0
    func cancel() {
        generation += 1; task?.cancel(); worker?.cancel(); running = false; status = "Cancelled."
    }
    func run(_ operation: @escaping @Sendable () throws -> Value) {
        cancel()
        let token = generation
        result = nil; running = true; status = "Working…"
        let worker = Task.detached(priority: .utility) { try operation() }
        self.worker = worker
        task = Task { [weak self] in
            do {
                let value = try await worker.value
                guard !Task.isCancelled, let self, token == self.generation else { return }
                self.result = value; self.running = false; self.status = "Complete."
            } catch {
                guard !Task.isCancelled, let self, token == self.generation else { return }
                self.running = false; self.status = error.localizedDescription
            }
        }
    }
}

struct FileStamp: Sendable, Equatable {
    let device: Int32
    let inode: UInt64
    let size: UInt64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    static func read(_ path: String) throws -> Self {
        var value = stat()
        guard lstat(path, &value) == 0 else { throw FileToolError("Cannot read file metadata: " + path) }
        return try make(value)
    }
    static func read(_ handle: FileHandle) throws -> Self {
        var value = stat()
        guard fstat(handle.fileDescriptor, &value) == 0 else { throw FileToolError("Cannot read open-file metadata.") }
        return try make(value)
    }
    private static func make(_ value: stat) throws -> Self {
        guard value.st_mode & S_IFMT == S_IFREG else { throw FileToolError("Choose a regular file. Symlinks, devices and folders are not accepted.") }
        return Self(device: value.st_dev, inode: value.st_ino, size: UInt64(max(0, value.st_size)),
                    modifiedSeconds: value.st_mtimespec.tv_sec, modifiedNanoseconds: value.st_mtimespec.tv_nsec)
    }
}

enum FileToolSupport {
    static func path(_ text: String) -> String {
        URL(fileURLWithPath: (text as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    static func open(_ path: String) throws -> (FileHandle, FileStamp) {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw FileToolError("Cannot open a regular file: " + String(cString: strerror(errno))) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { return (handle, try FileStamp.read(handle)) }
        catch { try? handle.close(); throw error }
    }
    @MainActor static func choose(files: Bool = true, directories: Bool = false, multiple: Bool = false) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = files; panel.canChooseDirectories = directories; panel.allowsMultipleSelection = multiple
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map(\.path)
    }
    @MainActor static func copy(_ text: String, privateCopy: Bool = false) {
        let pb = NSPasteboard.general
        pb.clearContents(); pb.setString(text, forType: .string)
        if privateCopy { pb.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
    }
}
