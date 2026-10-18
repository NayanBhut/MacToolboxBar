import CoreAudio
import Darwin
import Foundation

struct AudioClientReading: Sendable {
    let pid: Int32
    let name: String
    let bundle: String
    let input: Bool?
    let output: Bool?
    let inputDevices: [String]
    let outputDevices: [String]
    var active: Bool { input == true || output == true }
    var activityUnknown: Bool { input == nil || output == nil }
    var text: String {
        func state(_ flag: Bool?) -> String { flag.map { $0 ? "Active stream" : "No active stream" } ?? "Unavailable" }
        return "\(name) · PID \(pid)\nBundle: \(bundle)\nInput: \(state(input))\nOutput: \(state(output))\nInput devices: \(inputDevices.isEmpty ? "None reported" : inputDevices.joined(separator: ", "))\nOutput devices: \(outputDevices.isEmpty ? "None reported" : outputDevices.joined(separator: ", "))"
    }
}
@MainActor
final class AudioSourceModule: InspectionModule {
    init() {
        super.init(id: "tools.audiosources", title: "Audio Source Finder", symbol: "speaker.wave.2.bubble",
                   info: "Identify processes with active audio input / output streams and their devices. Uses system metadata, not audio recording. Requires macOS 14.2 or later.", collect: AudioSourceCollector.collect)
        showsInactiveToggle = true
    }
}
enum AudioSourceCollector {
    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func integers(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [UInt32]? {
        var property = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &property, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return [] }
        guard size % UInt32(MemoryLayout<UInt32>.size) == 0, size < 1_048_576 else { return nil }
        var values = [UInt32](repeating: 0, count: Int(size) / MemoryLayout<UInt32>.size)
        let result = values.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, bytes.baseAddress!)
        }
        guard result == noErr else { return nil }
        return Array(values.prefix(Int(size) / MemoryLayout<UInt32>.size))
    }
    private static func integer(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        integers(object, selector)?.first
    }
    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr else { return nil }
        // The Core Audio property contract transfers ownership of these CFStrings.
        return value?.takeRetainedValue() as String?
    }
    private static func deviceName(_ id: AudioObjectID) -> String { string(id, kAudioObjectPropertyName) ?? "Device \(id)" }
    private static func processName(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 1024)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return "Process" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    static func visible(_ rows: [AudioClientReading], includeInactive: Bool) -> [AudioClientReading] {
        rows.filter { includeInactive || $0.active || $0.activityUnknown }.sorted {
            if $0.active != $1.active { return $0.active }
            return ($0.name, $0.pid) < ($1.name, $1.pid)
        }
    }
    static func collect(_ request: InspectionRequest) -> InspectionReport {
        guard #available(macOS 14.2, *) else { return InspectionReport(summary: "Per-process audio activity requires macOS 14.2 or later. This Mac's version is unsupported for this tool.") }
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let objects = integers(system, kAudioHardwarePropertyProcessObjectList) else {
            return InspectionReport(summary: "Core Audio process inventory is unavailable.", warnings: ["No activity or silence is inferred from a failed query."])
        }
        var report = InspectionReport(summary: "Inspecting \(objects.count) registered Core Audio client(s).")
        var rows: [AudioClientReading] = []
        var unavailable = 0
        for object in objects {
            guard !Task.isCancelled else { break }
            guard let rawPID = integer(object, kAudioProcessPropertyPID) else { unavailable += 1; continue }
            let pid = Int32(bitPattern: rawPID)
            guard pid > 0 else { continue }
            let input = integer(object, kAudioProcessPropertyIsRunningInput).map { $0 != 0 }
            let output = integer(object, kAudioProcessPropertyIsRunningOutput).map { $0 != 0 }
            let inputs = integers(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput)
            let outputs = integers(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            if inputs == nil || outputs == nil || input == nil || output == nil { unavailable += 1 }
            rows.append(AudioClientReading(pid: pid, name: processName(pid), bundle: string(object, kAudioProcessPropertyBundleID) ?? "Not reported",
                                           input: input, output: output, inputDevices: (inputs ?? []).map(deviceName), outputDevices: (outputs ?? []).map(deviceName)))
        }
        let active = rows.filter(\.active)
        report.summary = "\(Set(active.map(\.pid)).count) process(es) with active audio streams · \(rows.count) readable audio client(s)."
        if unavailable > 0 { report.warnings.append("\(unavailable) client(s) had unreadable or partial properties, possibly because they exited during the sample.") }
        let shown = visible(rows, includeInactive: request.includeInactive)
        if shown.isEmpty { report.add("Audio clients", "No active streams were reported in this sample. Enable “Include inactive audio clients” to see registered idle clients.", expanded: true) }
        else {
            for (index, row) in shown.enumerated() { report.add("\(index + 1). \(row.name) · PID \(row.pid)", row.text, expanded: row.active) }
        }
        let defaultInput = integer(system, kAudioHardwarePropertyDefaultInputDevice)
        let defaultOutput = integer(system, kAudioHardwarePropertyDefaultOutputDevice)
        let systemOutput = integer(system, kAudioHardwarePropertyDefaultSystemOutputDevice)
        report.add("Default audio devices", "Input: \(defaultInput.flatMap { $0 == kAudioObjectUnknown ? nil : deviceName($0) } ?? "Unavailable")\nOutput: \(defaultOutput.flatMap { $0 == kAudioObjectUnknown ? nil : deviceName($0) } ?? "Unavailable")\nSystem sounds: \(systemOutput.flatMap { $0 == kAudioObjectUnknown ? nil : deviceName($0) } ?? "Unavailable")", expanded: true)
        report.add("What the flags mean", "Source: Core Audio process-object properties for active input / output streams and per-scope device lists. An active output stream can be silent or muted; it does not prove audible sound. An input stream can be a virtual audio source rather than a physical microphone. A browser helper identifies an audio process, not a particular browser tab. This is a momentary metadata sample, not a privacy audit. No audio is recorded, intercepted or muted.")
        return report
    }
}
