import Foundation

@main struct Tests {
    static func main() async throws {
        try await fixes()
        try await launcher()
        func quick(_ busy: Int, _ idle: Int, free: Int = 479672) -> String {
            "MemTotal:        1582936 kB\r\nMemAvailable:     238392 kB\r\nSwapCached:  1652 kB\r\nSwapTotal:   520908 kB\r\nSwapFree:  \(free) kB\r\ncpu  \(busy) 0 0 \(idle) 0 0 0 0 0 0\r\n445.82 1220.39\r\n"
        }
        let (s, a) = parseQuick(quick(100, 100))!, (_, b) = parseQuick(quick(125, 175))!
        precondition(s.total == 1545 && s.available == 232 && s.used == 1313 && s.swap == 40 && s.uptime == 445.82)
        precondition(cpuPercent(from: a, to: b) == 25 && cpuPercent(from: b, to: b) == nil)
        precondition(parseQuick("error: device offline") == nil && parseQuick("") == nil)
        let apps = parseApps("Total PSS by process:\n    289,001K: com.amazon.firebat (pid 5499 / activities)\n      2,649K: com.amazon.webview.chromium:AWVMetricsProcess (pid 19829)\n\nTotal PSS by OOM adjustment:\n  500,000K: Native\n    9K: x (pid 1)\n")
        precondition(apps.map(\.pid) == [5499, 19829] && apps[0].name == "Prime Video" && Int(apps[0].mb) == 282)
        precondition(parseApps("nothing").isEmpty)
        precondition(TVApp(package: "others2_cma_meminfo", pid: 1, mb: 1).isHardware && !apps[0].isHardware)
        precondition(Health(s) == .healthy)
        precondition(Health(parseQuick(quick(1, 1, free: 52076))!.0) == .critical)  // available, but nearly all swap in use
        print("all checks passed")
    }
}

/// Behaves like a TV's package manager and settings.
final class FakeTV: Shell, @unchecked Sendable {
    var serial = "G0ABC123", maker = "Amazon"
    var off: Set<String> = [], refuse: Set<String> = [], settings: [String: String] = [:], log: [String] = []
    var dropAfter = Int.max
    var installed: Set<String> = ["com.netflix.ninja", "com.example.keyboard"]
    var overlay: Set<String> = [], signatureClash = false, refuseOverlay = false, stuck = false, wontOpen = false
    @MainActor func install(_ apk: URL) async throws -> String {
        log.append("install")
        if log.count > dropAfter { throw TVError("Lost the connection to the TV.") }
        if signatureClash, installed.contains(launcherPackage) { return "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match]" }
        installed.insert(launcherPackage)
        return "Success"
    }
    @MainActor func shell(_ command: String) async throws -> String {
        log.append(command)
        if log.count > dropAfter { throw TVError("Lost the connection to the TV.") }
        let w = command.replacingOccurrences(of: " 2>&1; true", with: "").split(separator: " ").map(String.init)
        func list(_ s: Set<String>) -> String { s.map { "package:\($0)\r\n" }.joined() }
        switch w.prefix(2).joined(separator: " ") {
        case "getprop ro.serialno": return serial + "\r\n"
        case "getprop ro.product.manufacturer": return maker + "\n"
        case "pm list": return list(w.last == "-d" ? off : w.last == "-3" ? installed : installed.union(catalog.map(\.package)))
        case "pm disable-user": if !refuse.contains(w.last!) { off.insert(w.last!) }
        case "pm enable": off.remove(w.last!)
        case "pm uninstall": if !stuck { installed.remove(w.last!); overlay.remove(w.last!) }
        case "am start": return wontOpen ? "Error: Activity class does not exist." : "Starting: Intent"
        case "appops set": if !refuseOverlay { overlay.insert(w[2]) }
        case "appops get": return overlay.contains(w[2]) ? "SYSTEM_ALERT_WINDOW: allow; time=+3s ago\r\n" : "No operations.\r\n"
        case "settings get":
            return w[3] == "default_input_method" ? "com.example.keyboard/.IME" : settings[w[3]] ?? "null"
        case "settings list": return settings.map { "\($0)=\($1)\r\n" }.joined() + "device_name=Mom's TV\r\n"
        case "settings put": settings[w[3]] = w[4]
        case "settings delete": settings[w[3]] = nil
        default: break
        }
        return ""
    }
}

@MainActor func fixes() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = RecordStore(folder: folder), quiet: @MainActor (String) -> Void = { _ in }
    func saved(_ serial: String) -> TVRecord { try! store.load(serial, name: "") }

    // Looking changes nothing, hides what is already off, and never offers the keyboard.
    let tv = FakeTV(), fixer = Fixer(tv: tv, store: store)
    tv.off = ["com.amazon.cloud9"]; tv.settings = ["window_animation_scale": "1.5"]; tv.refuse = ["com.amazon.tahoe"]
    let seen = try await fixer.inspect()
    precondition(!tv.log.contains { $0.contains("disable") || $0.contains("settings put") || $0.contains("enable") })
    precondition(seen.name == "Mom's TV" && !seen.animationsOff)
    precondition(!seen.available.contains { ["com.amazon.cloud9", "com.example.keyboard"].contains($0.package) })
    precondition(seen.available.contains { $0.package == "com.netflix.ninja" && $0.group == .installed })

    // Applying twice then undoing restores exactly the starting point.
    let picks = seen.available.filter { $0.group != .installed }
    let refused = try await fixer.apply(picks, animationsOff: true, clearCaches: true, to: seen, progress: quiet)
    precondition(refused == ["Amazon Kids"] && !tv.off.contains("com.netflix.ninja"))
    let again = try await fixer.inspect()
    precondition(again.animationsOff && again.record.disabled.count == picks.count - 1)
    _ = try await fixer.apply([], animationsOff: true, clearCaches: false, to: seen, progress: quiet)
    precondition(saved(tv.serial).settings["window_animation_scale"] == "1.5")

    // Another TV at the same address is refused and shares no undo record.
    let other = FakeTV(); other.serial = "G0OTHER"
    let wrong = try? await Fixer(tv: other, store: store).apply(picks, animationsOff: true, clearCaches: true, to: seen, progress: quiet)
    precondition(wrong == nil && other.off.isEmpty)
    precondition(saved("G0OTHER").isEmpty)

    let left = try await fixer.undo(seen, progress: quiet)
    precondition(left.isEmpty && tv.off == ["com.amazon.cloud9"] && tv.settings == ["window_animation_scale": "1.5"])
    precondition(saved(tv.serial).isEmpty)

    // Losing the TV halfway still leaves everything already changed on record.
    tv.dropAfter = tv.log.count + 4
    let broken = try? await fixer.apply(picks, animationsOff: true, clearCaches: true, to: seen, progress: quiet)
    precondition(broken == nil)
    let changed = tv.off.subtracting(["com.amazon.cloud9"])
    precondition(!changed.isEmpty && changed.isSubset(of: Set(saved(tv.serial).disabled)))

    other.maker = "Samsung"
    let notFire = try? await Fixer(tv: other, store: store).inspect()
    precondition(notFire == nil)
    precondition(Set(catalog.map(\.package)).count == catalog.count)
    precondition(!catalog.contains { ["com.amazon.firebat", "com.amazon.avod", "com.amazon.tv.launcher"].contains($0.package) })
    precondition(neighbors(of: "10.0.5.7").count == 253 && neighbors(of: "bad").isEmpty)
}

@MainActor func launcher() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = RecordStore(folder: folder), quiet: @MainActor (String) -> Void = { _ in }
    let apk = URL(filePath: "/launcher.apk")
    func saved(_ serial: String) -> TVRecord { try! store.load(serial, name: "") }

    // Installing, twice, then undoing leaves the TV as it was.
    let tv = FakeTV(), fixer = Fixer(tv: tv, store: store), before = tv.installed
    let seen = try await fixer.inspect()
    precondition(!seen.launcherOn)
    let reset = try await fixer.installLauncher(apk, on: seen, progress: quiet)
    precondition(!reset && tv.overlay == [launcherPackage] && saved(tv.serial).launcher == true && !saved(tv.serial).isEmpty)
    precondition(tv.log.contains { $0.hasPrefix("am start -n \(launcherPackage)/") })  // Home is not heard until it has been opened once
    let after = try await fixer.inspect()
    precondition(after.launcherOn && !after.available.contains { $0.package == launcherPackage })
    let again = try await fixer.installLauncher(apk, on: after, progress: quiet)
    precondition(!again)
    let left = try await fixer.undo(after, progress: quiet)
    precondition(left.isEmpty && tv.installed == before && tv.overlay.isEmpty && saved(tv.serial).isEmpty)
    precondition(!tv.log.contains { $0.contains("com.amazon.tv.launcher") })

    // One signed with another key is replaced, and says so.
    tv.installed.insert(launcherPackage); tv.signatureClash = true
    let replaced = try await fixer.installLauncher(apk, on: seen, progress: quiet)
    precondition(replaced && tv.installed.contains(launcherPackage) && tv.overlay == [launcherPackage])
    tv.signatureClash = false

    // If it cannot be removed it stays on record for another try.
    tv.stuck = true
    let stuck = try await fixer.undo(seen, progress: quiet)
    precondition(stuck == ["Firefly Home"] && saved(tv.serial).launcher == true)
    tv.stuck = false
    _ = try await fixer.undo(seen, progress: quiet)

    // Without permission to draw over Amazon's screen it is not reported as working.
    tv.refuseOverlay = true
    let refused = try? await fixer.installLauncher(apk, on: seen, progress: quiet)
    precondition(refused == nil && saved(tv.serial).launcher == true)
    let half = try await fixer.inspect()
    precondition(!half.launcherOn)
    tv.refuseOverlay = false
    _ = try await fixer.undo(seen, progress: quiet)

    // It hears nothing until it has been opened, so failing to open is a failure.
    tv.wontOpen = true
    let unopened = try? await fixer.installLauncher(apk, on: seen, progress: quiet)
    precondition(unopened == nil)
    tv.wontOpen = false

    // Removing only the launcher leaves the cleanup alone, and works without a record.
    _ = try await fixer.apply(seen.available.filter { $0.package == "com.amazon.cloud9" }, animationsOff: false, clearCaches: false, to: seen, progress: quiet)
    _ = try await fixer.installLauncher(apk, on: seen, progress: quiet)
    let removed = try await fixer.removeLauncher(from: seen)
    precondition(removed && !tv.installed.contains(launcherPackage) && tv.off == ["com.amazon.cloud9"])
    precondition(saved(tv.serial).launcher == nil && saved(tv.serial).disabled == ["com.amazon.cloud9"])
    tv.installed.insert(launcherPackage)
    let unrecorded = try await fixer.removeLauncher(from: seen)
    precondition(unrecorded && !tv.installed.contains(launcherPackage))
    _ = try await fixer.undo(seen, progress: quiet)

    // Another TV at the same address is refused; losing the TV midway keeps the record.
    let other = FakeTV(); other.serial = "G0OTHER"
    let wrong = try? await Fixer(tv: other, store: store).installLauncher(apk, on: seen, progress: quiet)
    precondition(wrong == nil && !other.installed.contains(launcherPackage) && saved("G0OTHER").isEmpty)
    tv.dropAfter = tv.log.count + 2
    let broken = try? await fixer.installLauncher(apk, on: seen, progress: quiet)
    precondition(broken == nil && tv.installed.contains(launcherPackage) && saved(tv.serial).launcher == true)

    // Records from before the launcher existed still load.
    let old = Data(#"{"name":"TV","disabled":["com.amazon.cloud9"],"settings":{}}"#.utf8)
    let record = try JSONDecoder().decode(TVRecord.self, from: old)
    precondition(record.launcher == nil && !record.isEmpty)
}
