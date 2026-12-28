import Foundation
import IOKit

/// Keeps the Mac running with the lid closed. macOS allows that only to an administrator, so one password starts a small
/// root loop that restores normal sleep by itself: when the time is up, at 10% battery, or when Klil deletes `file`.
/// `file` holds the end time, so changing the timer or turning it off needs no second password, and quitting Klil can't leave it stuck.
enum Awake {
    static let file = NSHomeDirectory() + "/Library/Application Support/Klil/awake-until"
    static let forever = Date(timeIntervalSince1970: 9_999_999_999)

    static let loop = """
    trap '/usr/bin/pmset -a disablesleep 0; exit' TERM INT
    trap '' HUP
    /usr/bin/pmset -a disablesleep 1
    while t=$(/usr/bin/head -c 12 "$1") && [ "$t" -gt "$(/bin/date +%s)" ]; do
      b=$(/usr/bin/pmset -g batt)
      case $b in *"'Battery Power'"*)
        p=$(echo "$b" | /usr/bin/grep -o '[0-9]*%' | /usr/bin/head -1)
        [ "${p%?}" -gt 10 ] || break
      esac
      /bin/sleep 2
    done
    /usr/bin/pmset -a disablesleep 0
    /bin/sleep 1
    r=$(/usr/sbin/ioreg -r -d1 -c IOPMrootDomain)
    case $r in *'"AppleClamshellState" = Yes'*)
      case $r in *'"AppleClamshellCausesSleep" = Yes'*) /usr/bin/pmset sleepnow; esac
    esac
    """

    static var isOn: Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard s != 0 else { return false }
        defer { IOObjectRelease(s) }
        return IORegistryEntryCreateCFProperty(s, "SleepDisabled" as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
    }

    /// End time the running loop follows; nil if there is no such loop (none started, time passed, or left over from before a restart).
    static func until(file: String = file, now: Date = Date(), boot: Date = Date(timeIntervalSince1970: Double(sysctlValue("kern.boottime", timeval()).tv_sec))) -> Date? {
        guard let s = try? String(contentsOfFile: file, encoding: .utf8), let t = Double(s), t > now.timeIntervalSince1970,
              let made = try? FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date, made > boot else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    static func write(_ end: Date) throws {
        try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try "\(Int(end.timeIntervalSince1970))".write(toFile: file, atomically: true, encoding: .utf8)
    }
    static func clear() { try? FileManager.default.removeItem(atPath: file) }

    /// Shows the macOS password window. False if it was cancelled.
    private static func asRoot(_ script: String, _ prompt: String) -> Bool {
        Health.run("/usr/bin/osascript", [
            "-e", "on run argv",
            "-e", "do shell script \"/bin/sh -c \" & quoted form of item 1 of argv & \" klil \" & quoted form of item 2 of argv & \" >/dev/null 2>&1 &\" with prompt (item 3 of argv) with administrator privileges",
            "-e", "return \"ok\"", "-e", "end run", script, file, prompt], timeout: 180)?.hasPrefix("ok") == true
    }
    private static func wait(for on: Bool) -> Bool {
        for _ in 0..<40 where isOn != on { usleep(200_000) }
        return isOn == on
    }

    // Both block, so call them off the main thread.
    static func start(until end: Date, prompt: String) -> Bool {
        let running = isOn && until() != nil
        guard (try? write(end)) != nil else { return false }
        if running || (asRoot(loop, prompt) && wait(for: true)) { return true }
        clear()
        return false
    }
    static func stop(prompt: String) -> Bool {
        clear()
        // Still on: it was turned on elsewhere (Terminal), or the Mac restarted without a clean shutdown.
        return wait(for: false) || (asRoot("/usr/bin/pmset -a disablesleep 0", prompt) && wait(for: false))
    }
}
