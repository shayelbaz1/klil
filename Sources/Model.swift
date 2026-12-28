import AppKit
import UserNotifications

struct CleanResult { var before = 0.0, after = 0.0; var done: [String] = [], stuck: [String] = [], notReopened: [String] = [] }
enum Phase { case main, confirm, working, nameMode, result(CleanResult) }
enum Tab { case status, health }

@MainActor final class Model: ObservableObject {
    @Published var system = SystemState()
    @Published var apps: [AppInfo] = []
    @Published var picked: Set<String> = []
    @Published var phase = Phase.main
    @Published var tab = Tab.status { didSet { if tab == .health { loadHealth() } } }
    @Published var history: [(t: Date, gb: Double)] = []
    @Published var message: String?

    // Saved choices
    @Published private(set) var never: Set<String>
    @Published private(set) var restart: [String: Bool]
    @Published private(set) var modes: [Mode]
    @Published var notify: Bool { didSet { store.set(notify, forKey: "notify") } }
    @Published var statusIcon: Bool { didSet { store.set(statusIcon, forKey: "statusIcon"); onLevel(system.level) } }
    @Published var hotKey: Bool { didSet { store.set(hotKey, forKey: "hotKey"); onHotKey(hotKey) } }
    @Published var autoUpdate: Bool { didSet { store.set(autoUpdate, forKey: "autoUpdate"); if autoUpdate { checkForUpdate(manual: true) } } }
    @Published var language: String { didSet { store.set(language, forKey: "language"); Lang.use(language); onLevel(system.level) } }
    private(set) var dismissed: [String: Int]

    // Health
    @Published var fan: (rpm: Double, max: Double)?
    @Published var services: [Service]?
    @Published var startup: [String] = []
    @Published var leaks: [Leak] = []
    @Published var folders: [Folder] = []
    @Published var scanning = false
    @Published var onBattery = false
    @Published var days: [String: Day]

    // Awake with the lid closed
    @Published var awake = false
    @Published var awakeUntil: Date?
    @Published var awakeBusy = false

    var onLevel: (Level) -> Void = { _ in }
    var onHotKey: (Bool) -> Void = { _ in }

    let started = Date()
    private let store: UserDefaults
    private let meter = SystemMeter(), appMeter = AppMeter(), fanSensor = FanSensor()
    private let queue = DispatchQueue(label: "klil.apps", qos: .userInitiated)
    private var timer: Timer?, scan: Task<Void, Never>?
    private var lastUsed: [String: Date] = [:]
    private var firstSize: [String: (pid: pid_t, gb: Double, t: Date)] = [:]
    private var redSince: Date?, lastNotified: Date?, lastRecord = Date.distantPast
    private var wasHeavy = false
    private var isOpen = false, ticked = false, dismissedNow: Set<String> = []
    private(set) var cleanedStillFull = false

    init(store: UserDefaults = .standard) {
        self.store = store
        func saved<V: Decodable>(_ k: String, _ d: V) -> V { store.data(forKey: k).flatMap { try? JSONDecoder().decode(V.self, from: $0) } ?? d }
        never = Set(store.stringArray(forKey: "never") ?? [])
        restart = store.dictionary(forKey: "restart") as? [String: Bool] ?? [:]
        dismissed = store.dictionary(forKey: "dismissed") as? [String: Int] ?? [:]
        modes = saved("modes", [])
        days = saved("days", [:])
        statusIcon = store.bool(forKey: "statusIcon")     // off: plain gauge icon
        hotKey = store.bool(forKey: "hotKey")
        autoUpdate = store.bool(forKey: "autoUpdate")
        notify = store.object(forKey: "notify") as? Bool ?? true
        language = store.string(forKey: "language") ?? "auto"
        Lang.use(language)
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let p = a.bundleURL?.path, let id = Klil.outermostApp(p) else { return }
                MainActor.assumeIsolated { self?.lastUsed[id] = Date() }
            }
        }
    }

    private func save<V: Encodable>(_ k: String, _ v: V) { store.set(try? JSONEncoder().encode(v), forKey: k) }

    // MARK: sampling

    func start() { tick(); schedule(30) }

    private func schedule(_ every: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: every, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = every / 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func opened() {
        isOpen = true; ticked = false; dismissedNow = []; picked = []; message = nil; tab = .status
        if case .working = phase {} else { phase = .main }
        queue.async { [appMeter] in appMeter.reset() }
        tick(); schedule(3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.isOpen == true { self?.refreshApps() } }
    }

    func closed() { isOpen = false; apps = []; services = nil; schedule(30) }

    private func tick() {
        system = meter.sample()
        if !awakeBusy { readAwake() }
        let now = Date()
        if history.last.map({ now.timeIntervalSince($0.t) >= 25 }) ?? true { history.append((now, system.swapGB)) }
        history.removeAll { now.timeIntervalSince($0.t) > 3600 }
        onLevel(system.level)
        if system.level == .good { cleanedStillFull = false }
        redSince = system.level == .heavy ? (redSince ?? now) : nil
        if let r = redSince, now.timeIntervalSince(r) >= 60 {
            if !wasHeavy { wasHeavy = true; days[Self.day(now), default: Day()].spikes += 1; save("days", days) }
        } else if redSince == nil { wasHeavy = false }
        if notify, !isOpen, Klil.shouldNotify(redSince: redSince, last: lastNotified, now: now) {
            lastNotified = now
            send("heavy", T("notify.heavy.title"), T("notify.heavy.body"))
        }
        let diskTold = store.object(forKey: "diskTold") as? Date ?? .distantPast
        if notify, system.diskFreeGB / system.diskTotalGB < 0.05, now.timeIntervalSince(diskTold) > 7 * 86400 {
            store.set(now, forKey: "diskTold")
            send("disk", T("notify.disk.title"), T("notify.disk.body", Klil.size(system.diskFreeGB)))
        }
        if autoUpdate, now.timeIntervalSince(store.object(forKey: "updateChecked") as? Date ?? .distantPast) > 86400 { checkForUpdate(manual: false) }
        if isOpen {
            refreshApps(); fan = fanSensor?.read(); onBattery = Health.onBattery
        } else if now.timeIntervalSince(lastRecord) >= 600 { refreshApps() }
    }

    static func day(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func refreshApps() {
        queue.async { [appMeter] in
            let list = appMeter.sample()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.record(list)
                if self.isOpen { self.apply(list) }
            }
        }
    }

    /// Every ten minutes: feed the weekly summary and look for apps that keep growing.
    func record(_ list: [AppInfo], now: Date = Date()) {
        guard now.timeIntervalSince(lastRecord) >= 600 else { return }
        lastRecord = now
        var today = days[Self.day(now)] ?? Day()
        for a in list.prefix(8) { today.apps[a.name, default: 0] += a.gb }
        days[Self.day(now)] = today
        days = days.filter { $0.key > Self.day(now - 7 * 86400) }
        save("days", days)
        var found: [Leak] = []
        for a in list {
            guard let pid = a.running.first?.processIdentifier else { continue }
            guard let f = firstSize[a.id], f.pid == pid else { firstSize[a.id] = (pid, a.gb, now); continue }
            let over = now.timeIntervalSince(f.t)
            if Klil.leaking(from: f.gb, to: a.gb, over: over) { found.append(Leak(id: a.id, name: a.name, from: f.gb, to: a.gb, over: over)) }
        }
        leaks = found
    }

    func apply(_ list: [AppInfo]) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleURL.flatMap { Klil.outermostApp($0.path) }
        let now = Date()
        apps = list.map {
            var a = $0
            a.front = a.id == front
            a.seen = lastUsed[a.id] != nil
            a.idle = a.front ? 0 : now.timeIntervalSince(max(lastUsed[a.id] ?? started, started))
            return a
        }
        picked.formIntersection(apps.map(\.id))
        if !ticked {          // tick once per opening, so nothing moves under the user's hand
            ticked = true
            picked = recommendedIDs
        }
    }

    // MARK: choices

    func isRecommended(_ a: AppInfo) -> Bool { Klil.recommended(a, level: system.level, never: never, dismissed: dismissed) }
    var recommendedIDs: Set<String> { Set(apps.filter(isRecommended).map(\.id)) }
    func willRestart(_ a: AppInfo) -> Bool { restart[a.id] ?? Klil.restartByDefault.contains(a.bundleID) }
    func setRestart(_ a: AppInfo, _ on: Bool) { restart[a.id] = on; store.set(restart, forKey: "restart") }

    func setNever(_ a: AppInfo, _ on: Bool) {
        if on { never.insert(a.id); picked.remove(a.id) } else { never.remove(a.id) }
        store.set(Array(never), forKey: "never")
    }

    func toggle(_ a: AppInfo) {
        guard !never.contains(a.id) else { return }
        if picked.remove(a.id) == nil { picked.insert(a.id); return }
        if isRecommended(a), dismissedNow.insert(a.id).inserted {
            dismissed[a.id, default: 0] += 1
            store.set(dismissed, forKey: "dismissed")
        }
    }

    /// nil means some, not all.
    var allPicked: Bool? {
        let all = Klil.selectable(apps, never: never)
        if picked.isEmpty { return false }
        return !all.isEmpty && picked.isSuperset(of: all) ? true : nil
    }
    func toggleAll() {
        if allPicked == true { picked = []; message = nil; return }
        picked.formUnion(Klil.selectable(apps, never: never))
        if apps.contains(where: { $0.bundleID == Klil.claudeID && !picked.contains($0.id) }) { message = T("select.claude") }
    }

    func forgetLearning() { dismissed = [:]; store.removeObject(forKey: "dismissed"); objectWillChange.send() }

    func saveMode(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !picked.isEmpty else { return }
        modes.removeAll { $0.name == n }
        modes.append(Mode(name: n, apps: picked.sorted()))
        save("modes", modes)
        phase = .main; message = T("mode.saved", n)
    }
    func deleteMode(_ m: Mode) { modes.removeAll { $0 == m }; save("modes", modes) }
    /// Ticks the mode's open apps and goes to the usual confirm screen.
    func use(_ m: Mode) {
        picked = Set(m.apps).subtracting(never).intersection(apps.map(\.id))
        if picked.isEmpty { message = T("mode.nothing", m.name) } else { phase = .confirm }
    }

    var chosen: [AppInfo] { apps.filter { picked.contains($0.id) } }

    var headline: String {
        let top = apps.prefix(2), gb = Klil.size(top.reduce(0) { $0 + $1.gb })
        let who = top.isEmpty ? "" : " " + (top.count == 1 ? T("headline.one", top[0].name, gb) : T("headline.two", top[0].name, top[1].name, gb))
        return system.level == .good ? T("headline.good") : T(system.level == .busy ? "headline.busy" : "headline.heavy") + who
    }

    var rebootAdvice: String? {
        if cleanedStillFull && system.level != .good { return T("reboot.full") }
        if system.uptimeDays >= 14 { return T("reboot.uptime", "\(Int(system.uptimeDays))") }
        return nil
    }

    // MARK: health

    private func loadHealth() {
        DispatchQueue.global(qos: .utility).async {
            let labels = Health.startupLabels(), bad = Health.failingServices(labels)
            DispatchQueue.main.async { [weak self] in self?.startup = labels; self?.services = bad }
        }
    }

    /// One folder at a time and low priority, so the scan itself doesn't slow the Mac down.
    func scanFolders() {
        scanning = true; folders = []
        scan = Task.detached(priority: .utility) { [weak self] in
            let home = NSHomeDirectory(), fm = FileManager.default
            for n in ((try? fm.contentsOfDirectory(atPath: home)) ?? []).sorted() {
                if Task.isCancelled { break }
                let p = home + "/" + n
                var dir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &dir), dir.boolValue,
                      (try? fm.attributesOfItem(atPath: p)[.type] as? FileAttributeType) == .typeDirectory else { continue }
                let out = Health.run("/usr/bin/nice", ["-n", "15", "/usr/bin/du", "-sxk", p], timeout: 60)
                let f = Folder(id: n, gb: out.flatMap { Double($0.split(separator: "\t").first ?? "") }.map { $0 / 1_048_576 })
                await MainActor.run { [weak self] in
                    self?.folders = Array(((self?.folders ?? []) + [f]).sorted { ($0.gb ?? .infinity) > ($1.gb ?? .infinity) }.prefix(8))
                }
            }
            await MainActor.run { [weak self] in self?.scanning = false }
        }
    }
    func stopScan() { scan?.cancel() }

    var weekSpikes: Int { days.values.reduce(0) { $0 + $1.spikes } }
    var weekTop: [String] {
        days.values.reduce(into: [String: Double]()) { $0.merge($1.apps, uniquingKeysWith: +) }.sorted { $0.value > $1.value }.prefix(3).map(\.key)
    }

    // MARK: awake

    private func readAwake() { awake = Awake.isOn; awakeUntil = awake ? Awake.until() : nil }

    /// nil turns it off.
    func setAwake(until end: Date?) {
        awakeBusy = true; message = nil
        let ask = T(end == nil ? "awake.askOff" : "awake.ask")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = end.map { Awake.start(until: $0, prompt: ask) } ?? Awake.stop(prompt: ask)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.awakeBusy = false; self.readAwake()
                if !ok { self.message = T("awake.failed") }
            }
        }
    }

    // MARK: updates (off unless asked for; talks only to GitHub)

    static let repo = "shayelbaz1/klil"
    func checkForUpdate(manual: Bool) {
        store.set(Date(), forKey: "updateChecked")
        let mine = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        Task {
            struct Release: Decodable { let tag_name: String }
            var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!, timeoutInterval: 15)
            q.setValue("Klil", forHTTPHeaderField: "User-Agent")
            let data = try? await URLSession(configuration: .ephemeral).data(for: q).0
            let tag = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }?.tag_name
            if let tag, Klil.isNewer(tag, than: mine) {
                message = T("update.new", tag)
                if !manual { send("update", T("update.new", tag), T("update.where")) }
            } else if manual { message = tag == nil ? T("update.none") : T("update.current") }
        }
    }

    // MARK: cleaning

    /// Only called from the confirm screen. Polite quit only, never force.
    func clean(wait: Int = 45, settle: Int = 8) async {
        let targets = chosen.filter { !never.contains($0.id) }.map { (app: $0, restart: willRestart($0)) }
        guard !targets.isEmpty else { phase = .main; return }
        phase = .working
        var r = CleanResult(before: meter.sample().swapGB)
        for t in targets {
            t.app.running.forEach { _ = $0.terminate() }
            if dismissed.removeValue(forKey: t.app.id) != nil { store.set(dismissed, forKey: "dismissed") }
        }
        func open(_ a: AppInfo) -> Bool { a.running.contains { !$0.isTerminated } }
        for _ in 0..<wait where targets.contains(where: { open($0.app) }) { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(2))
        for t in targets {
            if open(t.app) { r.stuck.append(t.app.name); continue }
            r.done.append(t.app.name)
            guard t.restart else { continue }
            let c = NSWorkspace.OpenConfiguration()
            c.activates = false
            if t.app.bundleID == "com.google.Chrome" { c.arguments = ["--restore-last-session"] }
            if (try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: t.app.id), configuration: c)) == nil {
                r.notReopened.append(t.app.name)
            }
        }
        try? await Task.sleep(for: .seconds(settle))
        system = meter.sample()
        r.after = system.swapGB
        cleanedStillFull = system.level != .good
        picked = []
        phase = .result(r)
        if isOpen { refreshApps() }
    }

    /// Klil never drives the fan itself: on recent Macs that means switching off macOS's own heat management.
    static let fanApp = "com.crystalidea.macsfancontrol"
    func openFanControl() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.fanApp) else {
            NSWorkspace.shared.open(URL(string: "https://crystalidea.com/macs-fan-control")!)
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
        let c = UNMutableNotificationContent()
        c.title = T("fan.remind.title"); c.body = T("fan.remind.body"); c.categoryIdentifier = "klil"
        UNUserNotificationCenter.current().add(.init(identifier: "fan", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 900, repeats: false)))
        message = T("fan.howto")
    }

    private func send(_ id: String, _ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.categoryIdentifier = "klil"
        UNUserNotificationCenter.current().add(.init(identifier: id, content: c, trigger: nil))
    }
}
