import Carbon.HIToolbox
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    let model = Model(), popover = NSPopover()
    var item: NSStatusItem!
    var shown: String?
    var hotKeyRef: EventHotKeyRef?

    func applicationDidFinishLaunching(_: Notification) {
        if offerMove() { return }
        // First run: ask for a spot near the clock, otherwise a full menu bar hides the icon behind the notch.
        let spot = "NSStatusItem Preferred Position klil"
        if UserDefaults.standard.object(forKey: spot) == nil { UserDefaults.standard.set(0, forKey: spot) }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "klil"
        item.button?.action = #selector(click)
        item.button?.target = self
        popover.behavior = .transient
        popover.delegate = self
        model.onLevel = { [weak self] in self?.icon($0) }
        model.onHotKey = { [weak self] in self?.hotKey($0) }
        installHotKeyHandler()
        hotKey(model.hotKey)
        model.start()

        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.setNotificationCategories([.init(identifier: "klil", actions: [.init(identifier: "open", title: T("notify.open"), options: .foreground)],
                                           intentIdentifiers: [])])
        c.requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Asked once, when run from a disk image or Downloads. Never replaces an existing copy.
    func offerMove() -> Bool {
        let here = Bundle.main.bundlePath, target = "/Applications/Klil.app"
        guard !here.hasPrefix("/Applications/"), !here.hasPrefix(NSHomeDirectory() + "/Applications/"),
              !FileManager.default.fileExists(atPath: target), !UserDefaults.standard.bool(forKey: "askedMove") else { return false }
        UserDefaults.standard.set(true, forKey: "askedMove")
        let a = NSAlert()
        a.messageText = T("move.title"); a.informativeText = T("move.body")
        a.addButton(withTitle: T("move.yes")); a.addButton(withTitle: T("move.no"))
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        do { try FileManager.default.copyItem(atPath: here, toPath: target) } catch { NSAlert(error: error).runModal(); return false }
        let c = NSWorkspace.OpenConfiguration()
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: target), configuration: c) { _, _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
        return true
    }

    // Control-Option-K, through the one API that needs no Accessibility permission.
    func installHotKeyHandler() {
        var e = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { delegate.click() }
            return noErr
        }, 1, &e, nil, nil)
    }
    func hotKey(_ on: Bool) {
        if let r = hotKeyRef { UnregisterEventHotKey(r); hotKeyRef = nil }
        guard on else { return }
        let id = EventHotKeyID(signature: 0x4B4C_494C, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_K), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef) != noErr { NSSound.beep() }
    }

    func icon(_ l: Level) {
        let key = "\(l) \(model.statusIcon) \(Lang.code)"
        guard key != shown else { return }
        shown = key
        let text = T(["state.good", "state.busy", "state.heavy"][l.rawValue])
        let color: NSColor = [.systemGreen, .systemOrange, .systemRed][l.rawValue]
        let i = model.statusIcon
            ? NSImage(systemSymbolName: l.symbol, accessibilityDescription: text)?.withSymbolConfiguration(.init(paletteColors: [.white, color]))
            : NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: text)
        i?.isTemplate = !model.statusIcon      // template: follows the menu bar's own black/white
        item.button?.image = i
        item.button?.toolTip = text
    }

    @objc func click() { popover.isShown ? popover.performClose(nil) : show() }

    func show() {
        guard item != nil, !popover.isShown, let b = item.button else { return }
        model.opened()
        popover.contentViewController = NSHostingController(rootView: RootView(m: model))
        popover.contentSize = NSSize(width: 430, height: 680)   // before show, or it grows off the top of the screen
        NSApp.activate()     // opened from Spotlight or Applications: come to the front, or the first click elsewhere is lost
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_: Notification) {
        popover.contentViewController = nil      // free the window's memory while idle
        model.closed()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive _: UNNotificationResponse) async {
        await MainActor.run { show() }
    }
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
