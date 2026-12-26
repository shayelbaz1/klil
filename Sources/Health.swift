import AppKit
import IOKit
import IOKit.ps

struct Service: Identifiable, Equatable { let id: String; let runs: Int; let code: String }
struct Folder: Identifiable { let id: String; let gb: Double? }      // nil: took too long to measure
struct Leak: Identifiable { let id: String; let name: String; let from: Double; let to: Double; let over: TimeInterval }
struct Mode: Codable, Identifiable, Equatable { var id: String { name }; let name: String; let apps: [String] }
struct Day: Codable { var spikes = 0; var apps: [String: Double] = [:] }     // apps: summed GB samples, for ranking only

extension Klil {
    /// Doubled, by at least 1 GB, over at least 3 hours.
    static func leaking(from: Double, to: Double, over: TimeInterval) -> Bool {
        to >= from * 2 && to - from >= 1 && over >= 3 * 3600
    }

    /// Reads `launchctl print` output: a service that is down, keeps failing and keeps being started.
    static func failing(_ out: String) -> (runs: Int, code: String)? {
        func value(_ k: String) -> String? {
            out.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(k + " = ") }
                .map { String($0.components(separatedBy: " = ").dropFirst().joined(separator: " = ")) }
        }
        guard let runs = value("runs").flatMap({ Int($0) }), runs >= 20, value("state") != "running",
              let code = value("last exit code"), code != "0", !code.hasPrefix("(never") else { return nil }
        return (runs, code)
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: .letters).split(separator: ".").map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// What "select all" ticks: everything except locked apps and Claude.
    static func selectable(_ apps: [AppInfo], never: Set<String>) -> Set<String> {
        Set(apps.filter { !never.contains($0.id) && $0.bundleID != claudeID }.map(\.id))
    }
}

enum Health {
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        var late = false
        let kill = DispatchWorkItem { late = true; p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); kill.cancel()
        return late ? nil : String(decoding: data, as: UTF8.self)
    }

    /// Labels of non-Apple agents that start with this user's session.
    static func startupLabels() -> [String] {
        [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents"].flatMap { dir in
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".plist") }
                .compactMap { NSDictionary(contentsOfFile: "\(dir)/\($0)")?["Label"] as? String }
        }.sorted()
    }

    static func failingServices(_ labels: [String]) -> [Service] {
        labels.compactMap { l in
            run("/bin/launchctl", ["print", "gui/\(getuid())/\(l)"], timeout: 3).flatMap(Klil.failing).map { Service(id: l, runs: $0.runs, code: $0.code) }
        }
    }

    static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
    }
}

/// Read-only access to the fan sensors. Never writes to the SMC.
final class FanSensor {
    private struct Vers { var a: UInt8 = 0, b: UInt8 = 0, c: UInt8 = 0, d: UInt8 = 0, e: UInt16 = 0 }
    private struct Limits { var a: UInt16 = 0, b: UInt16 = 0, c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct Info { var size: UInt32 = 0, type: UInt32 = 0, attr: UInt8 = 0 }
    private struct Packet {
        var key: UInt32 = 0, vers = Vers(), limits = Limits(), info = Info(), pad: UInt16 = 0
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0, data: UInt32 = 0
        var bytes: (UInt64Bytes, UInt64Bytes, UInt64Bytes, UInt64Bytes) = (.init(), .init(), .init(), .init())
    }
    private struct UInt64Bytes { var b: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0, 0, 0, 0, 0) }
    private var port: io_connect_t = 0

    init?() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        guard MemoryLayout<Packet>.stride == 80, IOServiceOpen(s, mach_task_self_, 0, &port) == 0 else { return nil }
    }
    deinit { if port != 0 { IOServiceClose(port) } }

    private func call(_ p: Packet) -> Packet? {
        var i = p, o = Packet(), n = MemoryLayout<Packet>.stride
        return IOConnectCallStructMethod(port, 2, &i, n, &o, &n) == 0 && o.result == 0 ? o : nil
    }
    private func float(_ key: String) -> Double? {
        var p = Packet()
        p.key = key.utf8.reduce(0) { $0 << 8 | UInt32($1) }
        p.command = 9
        guard let meta = call(p), meta.info.size == 4, meta.info.type == 0x666C_7420 /* "flt " */ else { return nil }
        p.info.size = 4; p.command = 5
        guard let r = call(p) else { return nil }
        return withUnsafeBytes(of: r.bytes) { Double($0.loadUnaligned(as: Float.self)) }
    }
    /// Current and maximum speed of the first fan; nil on Macs without one.
    func read() -> (rpm: Double, max: Double)? {
        guard let rpm = float("F0Ac"), let top = float("F0Mx"), top > 0, rpm >= 0, rpm < top * 1.5 else { return nil }
        return (rpm, top)
    }
}
