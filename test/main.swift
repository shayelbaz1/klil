// Checks for Klil. Run through ../build.sh test
import SwiftUI

/// The health tab at full height, so a snapshot shows all of it.
struct HealthSnap: View {
    @ObservedObject var m: Model
    var body: some View {
        HealthView(m: m).padding(16).frame(width: 430, height: 1000)
            .environment(\.layoutDirection, Lang.isHebrew ? .rightToLeft : .leftToRight).environment(\.locale, Locale(identifier: Lang.code))
    }
}
/// Draws at 2x even when the lid is closed and there is no Retina screen.
final class RetinaWindow: NSWindow { override var backingScaleFactor: CGFloat { 2 } }
func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
func pump(_ s: TimeInterval) { RunLoop.main.run(until: Date() + s) }
let mode = CommandLine.arguments.dropFirst().first ?? "logic"
let suite = "klil.test.\(getpid())", store = UserDefaults(suiteName: suite)!
NSApplication.shared.setActivationPolicy(.accessory)

MainActor.assumeIsolated {
    defer { store.removePersistentDomain(forName: suite) }
    func app(_ id: String, gb: Double = 1, idle: Double = 4000, bid: String = "x") -> AppInfo {
        var a = AppInfo(id: id, name: id, bundleID: bid); a.gb = gb; a.idle = idle; return a
    }
    switch mode {
    case "logic":
        check(Klil.level(pressure: 1, swapMBps: 0, swapGB: 1, totalGB: 8) == .good, "calm is good")
        check(Klil.level(pressure: 1, swapMBps: 0, swapGB: 10, totalGB: 8) == .busy, "high swap alone is busy, not heavy")
        check(Klil.level(pressure: 4, swapMBps: 0, swapGB: 0, totalGB: 8) == .heavy, "critical pressure is heavy")
        let r = { (a: AppInfo, l: Level) in Klil.recommended(a, level: l, never: ["/n"], dismissed: ["/d": 3]) }
        check(r(app("/a"), .busy), "idle heavy app recommended")
        check(!r(app("/a"), .good), "nothing recommended when good")
        check(!r(app("/a", idle: 60), .heavy) && !r(app("/a", gb: 0.1), .heavy), "recent or small app not recommended")
        check(!r(app("/n"), .heavy) && !r(app("/d"), .heavy), "never-touch and dismissed not recommended")
        check(!r(app("/c", bid: Klil.claudeID), .heavy), "Claude never recommended")
        var snd = app("/a"); snd.audio = true; check(!r(snd, .heavy), "app with audio not recommended")
        let now = Date()
        check(!Klil.shouldNotify(redSince: now - 100, last: nil, now: now), "no alert before 3 minutes")
        check(Klil.shouldNotify(redSince: now - 181, last: nil, now: now), "alert after 3 minutes")
        check(!Klil.shouldNotify(redSince: now - 999, last: now - 1000, now: now), "at most hourly")
        check(Klil.offLimits("/System/Library/CoreServices/Finder.app"), "Finder off limits")
        check(Klil.outermostApp("/Applications/A.app/Contents/B.app/Contents/MacOS/B") == "/Applications/A.app", "helpers belong to outer app")
        check(Klil.leaking(from: 0.5, to: 2.8, over: 4 * 3600) && !Klil.leaking(from: 0.5, to: 2.8, over: 3600) && !Klil.leaking(from: 3, to: 4.5, over: 9e9), "growth detection")
        check(Klil.isNewer("v2.0.1", than: "2.0.0") && Klil.isNewer("2.10", than: "2.9.9") && !Klil.isNewer("v2.0", than: "2.0.0"), "version compare")
        let bad = "\tstate = spawn scheduled\n\truns = 19842\n\tlast exit code = 78: EX_CONFIG\n"
        check(Klil.failing(bad)?.runs == 19842 && Klil.failing(bad)?.code == "78: EX_CONFIG", "finds a crash-looping service")
        check(Klil.failing(bad.replacingOccurrences(of: "spawn scheduled", with: "running")) == nil
              && Klil.failing("runs = 1\nlast exit code = 1") == nil && Klil.failing("runs = 90\nlast exit code = 0") == nil, "healthy services not flagged")
        check(Klil.selectable([app("/a"), app("/n"), app("/c", bid: Klil.claudeID)], never: ["/n"]) == ["/a"], "select all skips locked apps and Claude")
        do {
            let m = Model(store: store)
            m.language = "he"; check(T("cancel") == "ביטול", "switch to Hebrew")
            m.language = "en"; check(T("cancel") == "Cancel" && Model(store: store).language == "en", "switch to English, and it is remembered")
        }
        // every text used in the code exists in both languages, with the same placeholders
        let he = Lang.load("he"), en = Lang.load("en")
        check(!en.isEmpty && Set(he.keys) == Set(en.keys), "both languages have the same texts")
        let holes = { (s: String) in Set(s.matches(of: #/\{\d\}/#).map { String($0.output) }) }
        check(en.allSatisfy { holes($0.value) == holes(he[$0.key]!) }, "same placeholders in both")
        let src = Lang.resources + "/../Sources", files = try! FileManager.default.contentsOfDirectory(atPath: src)
        let code = files.map { try! String(contentsOfFile: src + "/" + $0, encoding: .utf8) }.joined()
        let missing = en.keys.filter { !code.contains("\"\($0)\"") }
        check(missing.isEmpty, "no unused texts \(missing)")
        let used = code.matches(of: #/T\("([a-zA-Z.]+)"/#).map { String($0.output.1) }.filter { en[$0] == nil }
        check(used.isEmpty, "no missing texts \(used)")
        do {
            let m = Model(store: store), c = app("/c", bid: Klil.claudeID)
            m.system.pressure = 2
            m.apply([app("/a"), app("/b"), c]); m.picked = []
            check(m.allPicked == false, "none picked"); m.toggle(m.apps[0]); check(m.allPicked == nil, "some picked")
            m.toggleAll(); check(m.allPicked == true && m.picked == ["/a", "/b"] && m.message != nil, "select all leaves Claude and says so")
            m.toggle(c); m.saveMode(" Work "); check(m.modes == [Mode(name: "Work", apps: ["/a", "/b", "/c"])], "mode saved")
            m.toggleAll(); check(m.picked.isEmpty && m.dismissed.isEmpty, "second click clears, without counting as dismissals")
            m.use(m.modes[0]); if case .confirm = m.phase {} else { check(false, "mode goes to confirm") }
            check(m.picked.count == 3 && Model(store: store).modes.count == 1, "mode ticks its apps, asks first, survives relaunch")
            var g = app("/g", gb: 0.5); g.running = [NSRunningApplication.current]
            let t0 = Date(); m.record([g], now: t0); g.gb = 2.8; m.record([g], now: t0 + 4 * 3600)
            check(m.leaks.count == 1 && m.weekTop == ["/g"], "growing app and weekly summary recorded")
            m.deleteMode(m.modes[0])
        }
        let m = Model(store: store), t = app("/Applications/T.app")
        m.apply([t]); m.toggle(t); check(m.picked == [t.id], "tick"); m.setNever(t, true); check(m.picked.isEmpty, "never clears tick")
        m.toggle(t); check(m.picked.isEmpty, "locked app can't be ticked"); m.setRestart(t, true)
        check(!m.statusIcon, "plain icon by default"); m.statusIcon = true
        let m2 = Model(store: store); check(m2.statusIcon, "icon choice survives relaunch"); check(m2.never == [t.id] && m2.willRestart(t), "choices survive relaunch")
        do {   // the lid-closed loop, with a stand-in for pmset so nothing on this Mac changes
            let d = NSTemporaryDirectory() + suite, f = d + "/until", log = d + "/log", fake = d + "/pmset"
            try! FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: d) }
            func loop(_ end: Double?, battery: String, during: (Process) -> Void = { _ in }) -> (log: String, took: Double) {
                try? FileManager.default.removeItem(atPath: log)
                try! "#!/bin/sh\n[ \"$2\" = batt ] && { echo \"\(battery)\"; exit; }\necho \"$*\" >> '\(log)'\n".write(toFile: fake, atomically: true, encoding: .utf8)
                try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
                if let end { try! "\(Int(Date().timeIntervalSince1970 + end))".write(toFile: f, atomically: true, encoding: .utf8) }
                let p = Process(), t = Date(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.standardError = FileHandle.nullDevice
                p.arguments = ["-c", Awake.loop.replacingOccurrences(of: "/usr/bin/pmset", with: "'\(fake)'"), "klil", f]
                try! p.run(); during(p)
                while p.isRunning && Date().timeIntervalSince(t) < 20 { usleep(100_000) }
                if p.isRunning { p.terminate(); return ("still running", 20) }
                // with the lid closed right now, the loop rightly also asks for sleep at the end
                return (try! String(contentsOfFile: log, encoding: .utf8).replacingOccurrences(of: "sleepnow\n", with: ""), Date().timeIntervalSince(t))
            }
            let onOff = "-a disablesleep 1\n-a disablesleep 0\n", low = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t9%; discharging"
            let mid = low.replacingOccurrences(of: "9%", with: "66%"), plugged = low.replacingOccurrences(of: "Battery Power", with: "AC Power")
            var r = loop(4, battery: mid); check(r.log == onOff && r.took > 3 && r.took < 12, "awake: sleep returns when the time is up")
            r = loop(4, battery: plugged); check(r.log == onOff && r.took > 3, "awake: low battery is fine on the charger")
            r = loop(600, battery: low); check(r.log == onOff && r.took < 5, "awake: sleep returns at low battery")
            r = loop(600, battery: mid) { _ in usleep(1_000_000); try! FileManager.default.removeItem(atPath: f) }
            check(r.log == onOff && r.took < 6, "awake: turning off needs no password")
            r = loop(600, battery: mid) { usleep(1_000_000); $0.terminate() }; check(r.log == onOff && r.took < 6, "awake: sleep returns at shutdown")
            try! "\(Int(Date().timeIntervalSince1970) + 600)".write(toFile: f, atomically: true, encoding: .utf8)
            check(Awake.until(file: f, boot: .distantPast) != nil && Awake.until(file: f, boot: Date() + 60) == nil && Awake.until(file: f, now: Date() + 900, boot: .distantPast) == nil,
                  "awake: old timers are ignored")
        }
        // measurement vs `footprint`, the system tool behind Activity Monitor's number
        let me = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.google.Chrome" || $0.bundleIdentifier == Klil.claudeID }
        for a in me {
            let ours = Double(AppMeter.footprint(a.processIdentifier)!.bytes) / 1048576
            let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/top")
            p.arguments = ["-l", "1", "-pid", "\(a.processIdentifier)", "-stats", "mem"]; p.standardOutput = o; try! p.run()
            let last = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").last!
            let sys = Double(last.filter { $0.isNumber || $0 == "." })! * (last.contains("G") ? 1024 : 1)
            check(abs(ours - sys) / sys < 0.1, "\(a.localizedName!): ours \(Int(ours))MB, top \(Int(sys))MB")
        }
        let am = AppMeter(), t0 = Date(); let list = am.sample()
        print("sample took \(Int(Date().timeIntervalSince(t0) * 1000))ms"); pump(1); _ = list
        let again = am.sample()
        check((!again.isEmpty || ProcessInfo.processInfo.environment["CI"] != nil) && again.allSatisfy { $0.cpu != nil }, "app list has memory and CPU")
        for a in again.prefix(12) { print("  ", a.name, Klil.size(a.gb), "cpu \(Int((a.cpu ?? 0) * 100))%", a.audio ? "audio" : "") }
        let sm = SystemMeter(); _ = sm.sample(); pump(2); print(sm.sample())
    case "snap":      // <dir>: every screen, both languages, light and dark, with made-up data only
        let dir = CommandLine.arguments[2], now = Date()
        func demo(_ f: String, _ gb: Double, _ cpu: Double, idle: Double, _ bid: String = "x", front: Bool = false, audio: Bool = false) -> AppInfo {
            let p = "/System/Applications/\(f).app"
            var a = AppInfo(id: p, name: f, bundleID: bid); a.gb = gb; a.cpu = cpu; a.idle = idle; a.front = front; a.audio = audio; a.seen = true; a.watts = cpu * 4
            return a
        }
        for lang in ["he", "en"] { for dark in [false, true] {
            let m = Model(store: store)
            m.language = lang
            m.system = SystemState(usedGB: 6.4, totalGB: 8, swapGB: 5.2, swapMBps: 12, cpu: 0.37, diskFreeGB: 61, diskTotalGB: 926, pressure: 2, uptimeDays: 3.2, heat: 1)
            m.apps = [demo("Photos", 3.1, 0.42, idle: 0, front: true), demo("Preview", 2.4, 0.03, idle: 3 * 3600, Klil.browsers.first!),
                      demo("Music", 0.9, 0.06, idle: 5000, audio: true), demo("Notes", 0.5, 0.01, idle: 7200), demo("Calendar", 0.2, 0, idle: 900),
                      demo("Maps", 0.18, 0, idle: 1500), demo("Reminders", 0.12, 0, idle: 600)]
            m.setRestart(m.apps[1], true); m.setNever(m.apps[4], true)
            m.picked = m.recommendedIDs
            m.history = (0..<120).map { (i: Int) -> (t: Date, gb: Double) in
                let x = Double(i)
                return (now.addingTimeInterval((x - 119) * 30), 4 + 1.5 * sin(x / 16) + x / 90)
            }
            m.fan = (2350, 6800); m.onBattery = true
            m.leaks = [Leak(id: "l", name: "Music", from: 0.4, to: 1.9, over: 2 * 86400)]
            m.days = [Model.day(now): Day(spikes: 4, apps: ["Photos": 9, "Preview": 7, "Music": 3])]
            m.folders = [Folder(id: "Movies", gb: 182), Folder(id: "Pictures", gb: 96.4), Folder(id: "Library", gb: nil)]
            for (n, p, tab) in [("main", Phase.main, Tab.status), ("awake", .main, .status), ("health", .main, .health), ("confirm", .confirm, .status), ("mode", .nameMode, .status),
                                ("result", .result(.init(before: 5.2, after: 2.1, done: ["Preview"], stuck: ["Notes"])), .status)] {
                m.phase = p; m.tab = tab; m.awake = n == "awake"
                m.awakeUntil = m.awake ? Calendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: now) : nil
                if tab == .health { pump(1.5); m.startup = ["a", "b", "c"]; m.services = [Service(id: "com.example.helper", runs: 1240, code: "78: EX_CONFIG")] }
                m.message = nil
                let tall: CGFloat = n == "health" ? 1000 : 680
                let v = NSHostingView(rootView: Group { if n == "health" { HealthSnap(m: m) } else { RootView(m: m) } }.background(Color(nsColor: .windowBackgroundColor)))
                let w = RetinaWindow(contentRect: .init(x: -3000, y: 0, width: 430, height: tall), styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v
                w.orderFrontRegardless(); v.layoutSubtreeIfNeeded(); pump(0.3)
                let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 860, pixelsHigh: Int(tall) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                b.size = v.bounds.size; v.cacheDisplay(in: v.bounds, to: b)
                try! b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(lang)-\(dark ? "dark" : "light")-\(n).png"))
                w.close()
            }
        } }
        print("ok   snapshots")
    case "quit":
        let te = "/System/Applications/TextEdit.app", ws = NSWorkspace.shared
        func running() -> [NSRunningApplication] { ws.runningApplications.filter { $0.bundleIdentifier == "com.apple.TextEdit" } }
        guard running().isEmpty else { print("TextEdit is already open; skipped so your documents are safe"); exit(2) }
        func launch() { let c = NSWorkspace.OpenConfiguration(); c.activates = false
            ws.openApplication(at: URL(fileURLWithPath: te), configuration: c); pump(4) }
        @MainActor func run(restart: Bool, wait: Int) -> CleanResult {
            let m = Model(store: store); var a = AppInfo(id: te, name: "TextEdit", bundleID: "com.apple.TextEdit"); a.running = running()
            check(!a.running.isEmpty, "TextEdit is open")
            m.apply([a]); m.picked = [te]; m.setRestart(a, restart)
            var out: CleanResult?
            Task { await m.clean(wait: wait, settle: 0); if case .result(let r) = m.phase { out = r } }
            while out == nil { pump(0.2) }
            return out!
        }
        launch()
        let pid = running()[0].processIdentifier
        var r = run(restart: true, wait: 10); pump(3)
        check(r.done == ["TextEdit"] && r.stuck.isEmpty, "clean app quits")
        check(running().first.map { $0.processIdentifier != pid } ?? false, "and reopens with a new process")
        r = run(restart: false, wait: 10); pump(1)
        check(r.done == ["TextEdit"] && running().isEmpty, "close mode stays closed")
    case "stuck":     // <app path> <bundle id>: an app that refuses to quit must be left open and reported
        let id = CommandLine.arguments[2], bid = CommandLine.arguments[3], m = Model(store: store)
        var a = AppInfo(id: id, name: "refuser", bundleID: bid)
        a.running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bid }
        check(!a.running.isEmpty, "refuser is open")
        m.apply([a]); m.picked = [id]
        var out: CleanResult?
        Task { await m.clean(wait: 6, settle: 0); if case .result(let r) = m.phase { out = r } }
        while out == nil { pump(0.2) }
        check(out!.stuck == ["refuser"] && out!.done.isEmpty && !a.running[0].isTerminated, "left open and reported, not forced")
    default: print("unknown mode"); exit(64)
    }
}
