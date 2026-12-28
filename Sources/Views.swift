import SwiftUI
import ServiceManagement

extension Level {
    var color: Color { [.green, .orange, .red][rawValue] }
    var symbol: String { ["checkmark.circle.fill", "exclamationmark.circle.fill", "exclamationmark.triangle.fill"][rawValue] }
}
/// Marks a sentence with the interface's direction, so one that starts with a Latin name still reads right to left in Hebrew.
private func dir(_ s: String) -> String { (Lang.isHebrew ? "\u{200F}" : "") + s }
private func total(_ a: [AppInfo]) -> String { Klil.size(a.reduce(0) { $0 + $1.gb }) }

struct RootView: View {
    @ObservedObject var m: Model
    var body: some View {
        Group {
            switch m.phase {
            case .main:
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Picker("", selection: $m.tab) {
                            Text(T("tab.status")).tag(Tab.status)
                            Text(T("tab.health")).tag(Tab.health)
                        }.pickerStyle(.segmented).labelsHidden()
                        Spacer()
                        // Shows the other language, in that language, so it can be found by someone who can't read this one.
                        Button { m.language = Lang.isHebrew ? "en" : "he" } label: {
                            Label { Text(verbatim: Lang.isHebrew ? "English" : "עברית") } icon: { Image(systemName: "globe") }
                        }.accessibilityLabel(T("set.language"))
                    }
                    if let t = m.message {
                        HStack(alignment: .top) {
                            Label(dir(t), systemImage: "info.circle").font(.caption).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { m.message = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel(T("close"))
                        }.padding(8).background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if m.tab == .status { StatusView(m: m) } else { HealthView(m: m) }
                }
            case .confirm: ConfirmView(m: m)
            case .nameMode: NameModeView(m: m)
            case .working:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(T("working.title")).font(.headline)
                    Text(T("working.note")).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .result(let r): ResultView(m: m, r: r)
            }
        }
        .padding(16)
        .frame(width: 430, height: 680)
        .environment(\.layoutDirection, Lang.isHebrew ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Lang.code))
        .id(m.language)
    }
}

struct StatusView: View {
    @ObservedObject var m: Model
    var body: some View {
        let s = m.system
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: s.level.symbol).foregroundStyle(s.level.color).font(.title2)
                Text(dir(m.headline)).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Metric(T("memory"), String(format: "%.1f/%.0fGB", s.usedGB, s.totalGB), s.pressure >= 4 ? .heavy : s.pressure >= 2 ? .busy : .good,
                           T(s.pressure >= 4 ? "memory.high" : s.pressure >= 2 ? "memory.some" : "memory.ok"))
                    Metric(T("swap"), Klil.size(s.swapGB), s.swapGB < s.totalGB / 4 ? .good : s.swapGB < s.totalGB * 0.75 ? .busy : .heavy,
                           s.swapMBps >= 5 ? T("swap.active", "\(Int(s.swapMBps))") : T("swap.quiet"))
                }
                GridRow {
                    Metric(T("cpu"), "\(Int(s.cpu * 100))%", s.cpu < 0.6 ? .good : s.cpu < 0.85 ? .busy : .heavy, T(s.cpu < 0.6 ? "cpu.ok" : "cpu.high"))
                    let free = s.diskFreeGB / s.diskTotalGB
                    Metric(T("disk"), String(format: "%.0fGB", s.diskFreeGB), free > 0.1 ? .good : free > 0.05 ? .busy : .heavy,
                           free > 0.1 ? T("disk.ok") : T("disk.low", "\(Int(free * 100))"))
                }
            }
            HistoryGraph(points: m.history)
            AwakeRow(m: m)
            if let r = m.rebootAdvice { Label(dir(r), systemImage: "arrow.clockwise.circle").font(.caption).fixedSize(horizontal: false, vertical: true) }
            Divider()
            if s.level != .good, !m.apps.isEmpty, m.recommendedIDs.isEmpty {
                Text(T(Date().timeIntervalSince(m.started) < Klil.idleNeeded ? "learning" : "nothing.idle"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button { m.toggleAll() } label: {
                    Label(T("select.all"), systemImage: m.allPicked == true ? "checkmark.square.fill" : m.allPicked == nil ? "minus.square.fill" : "square")
                }.buttonStyle(.plain).accessibilityValue(T(m.allPicked == true ? "all" : m.allPicked == nil ? "some" : "none"))
                Spacer()
                if !m.recommendedIDs.isEmpty { Button(T("select.recommended")) { m.picked = m.recommendedIDs }.buttonStyle(.link) }
                ModesMenu(m: m)
            }.font(.callout)
            ScrollView {
                VStack(spacing: 2) { ForEach(m.apps) { AppRow(m: m, a: $0) } }
            }.frame(maxHeight: .infinity)
            HStack {
                let c = m.chosen
                Text(c.isEmpty ? T("picked.none") : T("picked", "\(c.count)", total(c))).font(.callout.bold())
                Spacer()
                SettingsMenu(m: m)
                Button(T("free")) { m.phase = .confirm }.buttonStyle(.borderedProminent).disabled(c.isEmpty)
            }
        }
    }
}

struct AwakeRow: View {
    @ObservedObject var m: Model
    var body: some View {
        HStack {
            Image(systemName: m.awake ? "cup.and.saucer.fill" : "cup.and.saucer").foregroundStyle(m.awake ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(!m.awake ? T("awake") : m.awakeUntil.map { $0 < Awake.forever ? T("awake.until", $0.formatted(.dateTime.hour().minute().locale(Locale(identifier: Lang.code)))) : T("awake.on") } ?? T("awake.on"))
                if m.awake { Text(T(m.awakeUntil == nil ? "awake.outside" : "awake.note")).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer()
            if m.awakeBusy { ProgressView().controlSize(.small) } else {
                Menu(T(m.awake ? "awake.change" : "awake.start")) {
                    ForEach([1, 2, 4, 8], id: \.self) { h in
                        Button(T(h == 1 ? "awake.hour" : "awake.hours", "\(h)")) { m.setAwake(until: Date() + Double(h) * 3600) }
                    }
                    Button(T("awake.forever")) { m.setAwake(until: Awake.forever) }
                }.fixedSize()
                if m.awake { Button(T("awake.stop")) { m.setAwake(until: nil) } }
            }
        }.font(.callout)
    }
}

struct Metric: View {
    let title, value, note: String, level: Level
    init(_ t: String, _ v: String, _ l: Level, _ n: String) { title = t; value = v; level = l; note = n }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: level.symbol).font(.caption2).foregroundStyle(level.color)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.title3.bold().monospacedDigit())
            Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

struct HistoryGraph: View {
    let points: [(t: Date, gb: Double)]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(T("graph.title"))
                Spacer()
                Text(T("graph.peak", Klil.size(points.map(\.gb).max() ?? 0)))
            }.font(.caption).foregroundStyle(.secondary)
            if points.count < 3 {
                Text(T("graph.empty")).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 36)
            } else {
                GeometryReader { g in     // time runs left to right, now at the right edge
                    let top = max(1, points.map(\.gb).max()! * 1.1), now = points.last!.t
                    Path { p in
                        for (i, q) in points.enumerated() {
                            let at = CGPoint(x: g.size.width * (1 - now.timeIntervalSince(q.t) / 3600), y: g.size.height * (1 - q.gb / top))
                            i == 0 ? p.move(to: at) : p.addLine(to: at)
                        }
                    }.stroke(Color.accentColor, lineWidth: 2)
                }.environment(\.layoutDirection, .leftToRight).frame(height: 36)
            }
        }
    }
}

struct AppRow: View {
    @ObservedObject var m: Model
    let a: AppInfo
    var body: some View {
        let locked = m.never.contains(a.id)
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { m.picked.contains(a.id) }, set: { _ in m.toggle(a) })) {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.id)).resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name).lineLimit(1)
                        Text(dir(note(locked))).font(.caption).foregroundStyle(m.isRecommended(a) ? .orange : .secondary).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Klil.size(a.gb)).monospacedDigit()
                        Text(a.cpu.map { T("app.cpu", "\(Int($0 * 100))") } ?? T("app.measuring")).font(.caption).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.toggleStyle(.checkbox).disabled(locked)
            Menu {
                Picker(T("app.action"), selection: Binding(get: { m.willRestart(a) }, set: { m.setRestart(a, $0) })) {
                    Text(T("app.close")).tag(false)
                    Text(T("app.restart")).tag(true)
                }.pickerStyle(.inline)
                Toggle(T("app.never"), isOn: Binding(get: { locked }, set: { m.setNever(a, $0) }))
            } label: { Image(systemName: locked ? "lock.fill" : "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(T("app.options", a.name))
        }.padding(.vertical, 4)
    }
    func note(_ locked: Bool) -> String {
        if locked { return T("app.never") }
        let act = m.willRestart(a) ? "  ·  " + T("app.willRestart") : ""
        if a.front { return T("app.front") + act }
        if a.audio { return T("app.audio") + act }
        if m.isRecommended(a) { return T("app.recommended", Klil.duration(a.idle)) + act }
        if !a.seen { return T("app.unseen") + act }
        return (a.idle < 60 ? T("app.justUsed") : T("app.idle", Klil.duration(a.idle))) + act
    }
}

struct ModesMenu: View {
    @ObservedObject var m: Model
    var body: some View {
        Menu(T("modes")) {
            ForEach(m.modes) { x in Button(x.name) { m.use(x) } }
            if !m.modes.isEmpty { Divider() }
            Button(T("modes.save")) { m.phase = .nameMode }.disabled(m.picked.isEmpty)
            if !m.modes.isEmpty { Menu(T("modes.delete")) { ForEach(m.modes) { x in Button(x.name) { m.deleteMode(x) } } } }
        }.fixedSize()
    }
}

struct NameModeView: View {
    @ObservedObject var m: Model
    @State private var name = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("mode.title")).font(.title2.bold())
            Text(T("mode.explain")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField(T("mode.placeholder"), text: $name).textFieldStyle(.roundedBorder).focused($focused).onSubmit { m.saveMode(name) }
            ForEach(m.chosen) { Text($0.name) }
            Spacer()
            HStack {
                Button(T("cancel")) { m.phase = .main }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(T("save")) { m.saveMode(name) }.buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.onAppear { focused = true }
    }
}

struct HealthView: View {
    @ObservedObject var m: Model
    var body: some View {
        let s = m.system
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Card(T("heat"), "thermometer.medium") {
                    row(T(["heat.normal", "heat.warm", "heat.hot"][s.heat]), m.fan.map { $0.rpm < 1 ? T("fan.off") : T("fan.rpm", "\(Int($0.rpm))", "\(Int($0.max))") } ?? "")
                    if let top = m.apps.max(by: { ($0.cpu ?? 0) < ($1.cpu ?? 0) }), let c = top.cpu, c >= 0.1 { line(T("heat.top", top.name, "\(Int(c * 100))")) }
                    if m.fan != nil {
                        Button(T("fan.max")) { m.openFanControl() }
                        line(T("fan.note"))
                    }
                }
                if m.onBattery, let top = m.apps.max(by: { ($0.watts ?? 0) < ($1.watts ?? 0) }), let w = top.watts, w >= 0.1 {
                    Card(T("battery"), "battery.50") { line(T("battery.top", top.name, String(format: "%.1f", w))) }
                }
                Card(T("leaks"), "chart.line.uptrend.xyaxis") {
                    if m.leaks.isEmpty { line(T("leaks.none")) }
                    ForEach(m.leaks) { line(T("leaks.one", $0.name, Klil.size($0.from), Klil.size($0.to), Klil.duration($0.over)), .orange) }
                }
                Card(T("week"), "calendar") {
                    line(T("week.spikes", "\(m.weekSpikes)"))
                    if !m.weekTop.isEmpty { line(T("week.top", m.weekTop.joined(separator: ", "))) }
                }
                Card(T("services"), "gearshape.2") {
                    if let bad = m.services {
                        if bad.isEmpty { line(T("services.none")) }
                        ForEach(bad) { b in
                            Text(b.id).font(.caption.monospaced()).textSelection(.enabled)
                            line(T("services.one", "\(b.runs)", b.code), .orange)
                        }
                        line(T("startup.count", "\(m.startup.count)"))
                        Button(T("startup.open")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                        }
                    } else { ProgressView().controlSize(.small) }
                }
                Card(T("folders"), "internaldrive") {
                    ForEach(m.folders) { f in row(f.id, f.gb.map(Klil.size) ?? T("folders.slow")) }
                    if m.scanning { HStack { ProgressView().controlSize(.small); Button(T("folders.stop")) { m.stopScan() } } }
                    else { Button(T("folders.scan")) { m.scanFolders() } }
                    line(T("folders.note"))
                }
                line(T("uptime", Klil.duration(s.uptimeDays * 86400)))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    func line(_ t: String, _ c: Color = .secondary) -> some View {
        Text(dir(t)).font(.caption).foregroundStyle(c).fixedSize(horizontal: false, vertical: true)
    }
    func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(); Text(b).foregroundStyle(.secondary).monospacedDigit() }.font(.callout)
    }
}

struct Card<C: View>: View {
    let title, icon: String, content: C
    init(_ t: String, _ i: String, @ViewBuilder _ c: () -> C) { title = t; icon = i; content = c() }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { Label(title, systemImage: icon).font(.headline); content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ConfirmView: View {
    @ObservedObject var m: Model
    var body: some View {
        let c = m.chosen
        VStack(alignment: .leading, spacing: 12) {
            Text(T("confirm.title")).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(c) { a in
                        Label {
                            VStack(alignment: .leading) {
                                Text(a.name).bold()
                                Text(T(m.willRestart(a) ? "confirm.restart" : "confirm.close")).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: m.willRestart(a) ? "arrow.clockwise" : "xmark.circle") }
                    }
                    Divider()
                    warning("warn.save")
                    if c.contains(where: { Klil.browsers.contains($0.bundleID) }) { warning("warn.forms") }
                    if c.contains(where: { $0.bundleID == Klil.claudeID }) { warning("warn.claude") }
                    if c.contains(where: \.audio) { warning("warn.audio") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(T("cancel")) { m.phase = .main }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(T("confirm.yes")) { Task { await m.clean() } }.buttonStyle(.borderedProminent).disabled(c.isEmpty)
            }
        }
    }
    func warning(_ k: String) -> some View {
        Label(T(k), systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

struct ResultView: View {
    @ObservedObject var m: Model
    let r: CleanResult
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(T(r.done.isEmpty ? "result.nothing" : "result.done")).font(.title2.bold())
            Text(T("result.swap", Klil.size(r.before), Klil.size(r.after))).font(.headline)
            if r.after >= r.before - 0.1, !r.done.isEmpty { Text(T("result.wait")).foregroundStyle(.secondary) }
            if !r.done.isEmpty { Text(dir(T("result.handled", r.done.joined(separator: ", ")))) }
            if !r.stuck.isEmpty { Text(dir(T("result.stuck", r.stuck.joined(separator: ", ")))).foregroundStyle(.orange) }
            if !r.notReopened.isEmpty { Text(dir(T("result.notReopened", r.notReopened.joined(separator: ", ")))).foregroundStyle(.orange) }
            if let a = m.rebootAdvice { Label(dir(a), systemImage: "arrow.clockwise.circle") }
            Spacer()
            Button(T("result.back")) { m.phase = .main }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsMenu: View {
    @ObservedObject var m: Model
    @State private var login = SMAppService.mainApp.status == .enabled
    var body: some View {
        Menu {
            Toggle(T("set.notify"), isOn: $m.notify)
            Toggle(T("set.icon"), isOn: $m.statusIcon)
            Toggle(T("set.hotkey"), isOn: $m.hotKey)
            Toggle(T("set.login"), isOn: Binding(get: { login }, set: {
                do { $0 ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { NSSound.beep() }
                login = SMAppService.mainApp.status == .enabled
            }))
            Picker(T("set.language"), selection: $m.language) {
                Text(T("set.auto")).tag("auto")
                Text(verbatim: "עברית").tag("he")
                Text(verbatim: "English").tag("en")
            }
            Divider()
            Toggle(T("set.update"), isOn: $m.autoUpdate)
            Button(T("set.updateNow")) { m.checkForUpdate(manual: true) }
            Button(T("set.releases")) { NSWorkspace.shared.open(URL(string: "https://github.com/\(Model.repo)/releases")!) }
            Divider()
            Button(T("set.forget")) { m.forgetLearning() }
            Button(T("set.quit")) { NSApp.terminate(nil) }
        } label: { Image(systemName: "gearshape") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(T("settings"))
    }
}
