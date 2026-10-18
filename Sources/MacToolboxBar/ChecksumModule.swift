import CryptoKit
import Foundation

struct FileDigests: Sendable {
    let bytes: UInt64
    let sha256: String
    let sha512: String
    let md5: String
}
enum FileChecksum {
    static func digest(_ path: String) throws -> FileDigests {
        let (handle, before) = try FileToolSupport.open(path)
        defer { try? handle.close() }
        var sha256 = SHA256(); var sha512 = SHA512(); var md5 = Insecure.MD5(); var bytes: UInt64 = 0
        let deadline = ProcessInfo.processInfo.systemUptime + 120
        while true {
            try Task.checkCancellation()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw FileToolError("Hashing exceeded two minutes. No partial hash is shown.") }
            guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else { break }
            sha256.update(data: chunk); sha512.update(data: chunk); md5.update(data: chunk); bytes += UInt64(chunk.count)
        }
        guard try before == FileStamp.read(handle), try before == FileStamp.read(path), bytes == before.size else {
            throw FileToolError("File changed while hashing. Run again against a stable file.")
        }
        func hex<D: Digest>(_ digest: D) -> String { digest.map { String(format: "%02x", $0) }.joined() }
        return FileDigests(bytes: bytes, sha256: hex(sha256.finalize()), sha512: hex(sha512.finalize()), md5: hex(md5.finalize()))
    }
    static func verification(_ expected: String, actual: FileDigests) -> String {
        let value = expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return "No expected checksum supplied." }
        guard value.allSatisfy(\.isHexDigit), [32, 64, 128].contains(value.count) else { return "Enter a bare MD5, SHA-256 or SHA-512 hexadecimal checksum." }
        let computed = value.count == 32 ? actual.md5 : value.count == 64 ? actual.sha256 : actual.sha512
        return value == computed ? "MATCH — file matches the supplied checksum." : "MISMATCH — file does not match the supplied checksum."
    }
}
@MainActor final class ChecksumModule: InspectionModule {
    init() {
        super.init(id: "tools.checksum", title: "File Checksum Verifier", symbol: "checkmark.shield",
                   info: "Stream SHA-256, SHA-512 and legacy MD5 checksums, inspired by GtkHash. Compare with an expected value without uploading files.",
                   pathPrompt: "Choose a regular file. Hashing is streamed and can be cancelled.", allowsFiles: true,
                   optionPrompt: "Expected checksum (optional, hex only)", collect: Self.collect)
    }
    nonisolated static func collect(_ request: InspectionRequest) -> InspectionReport {
        guard !request.path.isEmpty else { return InspectionReport(summary: "Choose a regular file first.") }
        do {
            let path = FileToolSupport.path(request.path)
            let hashes = try FileChecksum.digest(path)
            var report = InspectionReport(summary: FileChecksum.verification(request.option, actual: hashes))
            report.add("File", "\(path)\n\(InspectionSupport.bytes(hashes.bytes)) read", expanded: true)
            report.add("Checksums", "SHA-256\n\(hashes.sha256)\n\nSHA-512\n\(hashes.sha512)\n\nMD5 (legacy compatibility only)\n\(hashes.md5)", expanded: true)
            report.add("Interpretation", "Checksums establish agreement with the supplied value, not the publisher's identity. MD5 is unsuitable for security validation. Source: CryptoKit, read-only streaming with before / after file metadata checks.")
            return report
        } catch { return InspectionReport(summary: "Checksum could not be computed.", warnings: [error.localizedDescription]) }
    }
}
