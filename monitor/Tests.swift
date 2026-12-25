import Foundation

@main struct Tests {
    static func main() async throws {
        try await fixes()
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
    let installed: Set<String> = ["com.netflix.ninja", "com.example.keyboard"]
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
