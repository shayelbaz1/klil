import AppKit
import CoreAudio

enum Level: Int { case good, busy, heavy }

struct SystemState {
    var usedGB = 0.0, totalGB = 0.0, swapGB = 0.0
    var swapMBps = 0.0          // average over the last ~30 s
    var cpu = 0.0               // 0...1
    var diskFreeGB = 0.0, diskTotalGB = 1.0
    var pressure = 1            // 1 normal, 2 warning, 4 critical (kernel's own verdict)
    var uptimeDays = 0.0
    var heat = 0                // 0 normal, 1 warm, 2 hot (macOS thermal state)
    var level: Level { Klil.level(pressure: pressure, swapMBps: swapMBps, swapGB: swapGB, totalGB: totalGB) }
}

struct AppInfo: Identifiable {
    let id: String              // bundle path
    let name: String
    let bundleID: String
    var gb = 0.0
    var cpu: Double?            // 1.0 = one full core; nil until measured twice
    var watts: Double?          // estimated by macOS, CPU/GPU work only
    var audio = false
    var front = false
    var seen = false            // used at least once since Klil started
    var idle: TimeInterval = 0
    var running: [NSRunningApplication] = []
}

/// Pure decisions, covered by test/main.swift.
enum Klil {
    static let idleNeeded: TimeInterval = 30 * 60
    static let minGB = 0.3
    static let restartByDefault: Set = ["com.google.Chrome", "com.anthropic.claudefordesktop"]
    static let ownID = "local.klil.app"
    static let claudeID = "com.anthropic.claudefordesktop"
    static let browsers: Set = ["com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac",
                                "company.thebrowser.Browser", "com.brave.Browser", "com.openai.atlas"]

    // High swap alone doesn't mean slow right now, so it can reach "busy" but never "heavy".
    static func level(pressure: Int, swapMBps: Double, swapGB: Double, totalGB: Double) -> Level {
        if pressure >= 4 || swapMBps >= 50 || (pressure >= 2 && swapMBps >= 20) { return .heavy }
        if pressure >= 2 || swapMBps >= 5 || swapGB >= totalGB / 2 { return .busy }
        return .good
    }

    static func recommended(_ a: AppInfo, level: Level, never: Set<String>, dismissed: [String: Int]) -> Bool {
        level != .good && a.gb >= minGB && a.idle >= idleNeeded && !a.audio && !a.front
            && a.bundleID != claudeID && !never.contains(a.id) && dismissed[a.id, default: 0] < 3
    }

    /// Notify after 3 minutes of continuous red, at most hourly.
    static func shouldNotify(redSince: Date?, last: Date?, now: Date) -> Bool {
        guard let redSince, now.timeIntervalSince(redSince) >= 180 else { return false }
        return last.map { now.timeIntervalSince($0) >= 3600 } ?? true
    }

    static func outermostApp(_ path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? (path.hasSuffix(".app") ? path : nil)
    }

    static func offLimits(_ path: String) -> Bool {
        path.hasPrefix("/System/Library/") || path.hasPrefix("/Library/") || path.hasPrefix("/usr/")
            || path == Bundle.main.bundlePath
    }

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60), h = m / 60, d = h / 24
        guard Lang.isHebrew else { return m < 1 ? "under a minute" : m < 60 ? "\(m) min" : h < 24 ? "\(h) h" : d == 1 ? "1 day" : "\(d) days" }
        if m < 1 { return "פחות מדקה" }
        if m == 1 { return "דקה" }
        if m < 60 { return "\(m) דקות" }
        if h == 1 { return "שעה" }
        if h == 2 { return "שעתיים" }
        if h < 24 { return "\(h) שעות" }
        return d == 1 ? "יום" : d == 2 ? "יומיים" : "\(d) ימים"
    }

    static func size(_ gb: Double) -> String {
        gb >= 1 ? String(format: "%.1fGB", gb) : String(format: "%.0fMB", gb * 1024)
    }
}

private func sysctlValue<T: BitwiseCopyable>(_ name: String, _ initial: T) -> T {
    var v = initial, n = MemoryLayout<T>.size
    sysctlbyname(name, &v, &n, nil, 0)
    return v
}

final class SystemMeter {
    private let host = mach_host_self()
    private var lastTicks: (busy: Double, all: Double)?
    private var swaps: [(t: Date, pages: UInt64)] = []

    func sample() -> SystemState {
        var s = SystemState()
        let gb = 1_073_741_824.0, page = Double(vm_kernel_page_size)
        s.totalGB = Double(ProcessInfo.processInfo.physicalMemory) / gb

        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
        s.usedGB = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page / gb

        let now = Date()
        swaps.append((now, vm.swapins &+ vm.swapouts))
        while swaps.count > 2, now.timeIntervalSince(swaps[1].t) >= 28 { swaps.removeFirst() }
        if let f = swaps.first, now.timeIntervalSince(f.t) > 0.5 {
            s.swapMBps = Double(swaps.last!.pages &- f.pages) * page / 1_048_576 / now.timeIntervalSince(f.t)
        }
        s.swapGB = Double(sysctlValue("vm.swapusage", xsw_usage()).xsu_used) / gb
        s.pressure = Int(sysctlValue("kern.memorystatus_vm_pressure_level", Int32(1)))

        var cpu = host_cpu_load_info()
        var c = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &cpu) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &c) }
        }
        let t = cpu.cpu_ticks   // user, system, idle, nice
        let busy = Double(t.0) + Double(t.1) + Double(t.3), all = busy + Double(t.2)
        if let l = lastTicks, all > l.all { s.cpu = (busy - l.busy) / (all - l.all) }
        lastTicks = (busy, all)

        if let v = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            s.diskFreeGB = (v[.systemFreeSize] as? Double ?? 0) / gb
            s.diskTotalGB = max(1, (v[.systemSize] as? Double ?? 0) / gb)
        }
        s.uptimeDays = (now.timeIntervalSince1970 - Double(sysctlValue("kern.boottime", timeval()).tv_sec)) / 86400
        s.heat = min(2, ProcessInfo.processInfo.thermalState.rawValue)
        return s
    }
}

/// Per-app memory (phys_footprint: includes compressed and swapped) and CPU, helpers counted with their app.
final class AppMeter: @unchecked Sendable {   // only touched from Model.queue
    private var last: [pid_t: (cpu: UInt64, nj: UInt64)] = [:]
    private var lastTime: Date?
    private let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    // Private but long-stable call; ties WebKit/CLI helpers to the app that owns them. Without it they are just not counted.
    private let responsible: ((pid_t) -> pid_t)? = {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        let f = unsafeBitCast(p, to: (@convention(c) (pid_t) -> pid_t).self)
        return { f($0) }
    }()

    static func footprint(_ pid: pid_t) -> (bytes: UInt64, cpu: UInt64, nj: UInt64)? {
        var r = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return ok == 0 ? (r.ri_phys_footprint, r.ri_user_time + r.ri_system_time, r.ri_energy_nj) : nil
    }

    func sample() -> [AppInfo] {
        var apps: [String: AppInfo] = [:], byPid: [pid_t: String] = [:]
        for r in NSWorkspace.shared.runningApplications where r.activationPolicy != .prohibited {
            guard let p = r.bundleURL?.path, let id = Klil.outermostApp(p), !Klil.offLimits(id), r.bundleIdentifier != Klil.ownID else { continue }
            byPid[r.processIdentifier] = id
            if p == id || apps[id] == nil {
                let old = apps[id]?.running ?? []
                let name = p == id ? r.localizedName : nil
                apps[id] = AppInfo(id: id, name: name ?? FileManager.default.displayName(atPath: id).replacingOccurrences(of: ".app", with: ""),
                                   bundleID: Bundle(path: id)?.bundleIdentifier ?? r.bundleIdentifier ?? id, running: old)
            }
            apps[id]!.running.append(r)
        }
        // Quitting the main app is enough; helpers are only asked directly when they run alone.
        for (id, a) in apps {
            let main = a.running.filter { $0.bundleURL?.path == id }
            if !main.isEmpty { apps[id]!.running = main }
        }

        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        pids = Array(pids.prefix(max(0, count)))
        var buf = [CChar](repeating: 0, count: 4096)
        func owner(_ pid: pid_t) -> String? {
            if let id = byPid[pid] { return id }
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
            return Klil.outermostApp(String(cString: buf)).flatMap { apps[$0] == nil ? nil : $0 }
        }
        let audio = Self.audioPids(), now = Date()
        let dt = lastTime.map { now.timeIntervalSince($0) }
        var seen: [pid_t: (cpu: UInt64, nj: UInt64)] = [:]
        for pid in pids where pid > 0 {
            guard let u = Self.footprint(pid) else { continue }
            guard let id = owner(pid) ?? responsible.flatMap({ owner($0(pid)) }) else { continue }
            seen[pid] = (u.cpu, u.nj)
            apps[id]!.gb += Double(u.bytes) / 1_073_741_824
            if let dt, dt > 0.3 {
                let old = last[pid] ?? (u.cpu, u.nj)
                let used = u.cpu >= old.cpu ? u.cpu - old.cpu : 0
                apps[id]!.watts = (apps[id]!.watts ?? 0) + Double(u.nj >= old.nj ? u.nj - old.nj : 0) / 1e9 / dt
                apps[id]!.cpu = (apps[id]!.cpu ?? 0) + Double(used) * tick / dt
            }
            if audio.contains(pid) { apps[id]!.audio = true }
        }
        last = seen
        lastTime = now
        return apps.values.filter { $0.gb >= 0.05 }.sorted { $0.gb > $1.gb }
    }

    /// Forget CPU history, so reopening the window doesn't average over hours.
    func reset() { last = [:]; lastTime = nil }

    private static func audioPids() -> Set<pid_t> {
        func addr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        var a = addr(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var objs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &objs) == 0 else { return [] }
        var result = Set<pid_t>()
        for o in objs {
            var on: UInt32 = 0, n = UInt32(4), pid: pid_t = 0
            var r = addr(kAudioProcessPropertyIsRunning), p = addr(kAudioProcessPropertyPID)
            guard AudioObjectGetPropertyData(o, &r, 0, nil, &n, &on) == 0, on != 0 else { continue }
            n = 4
            if AudioObjectGetPropertyData(o, &p, 0, nil, &n, &pid) == 0 { result.insert(pid) }
        }
        return result
    }
}
