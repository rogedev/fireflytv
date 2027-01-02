import Foundation

protocol Shell: Sendable {
    func shell(_ command: String) async throws -> String
    func install(_ apk: URL) async throws -> String
}
extension ADB: Shell {}

enum FixGroup: String, CaseIterable {
    case tracking = "Tracking, ads and tutorials"
    case amazon = "Amazon apps"
    case alexa = "Alexa"
    case installed = "Installed apps"

    var note: String {
        switch self {
        case .tracking: "Safe to turn off on any TV."
        case .amazon: "Leave on anything this household uses."
        case .alexa: "The remote's mic button stops working without Alexa voice."
        case .installed: "Turn off only apps nobody here opens. They stay installed."
        }
    }
}

struct Fix: Identifiable, Hashable {
    let package, title: String
    let group: FixGroup
    var id: String { package }
}

let catalog: [Fix] = [
    (.tracking, [
        ("com.amazon.client.metrics", "Usage tracking"), ("com.amazon.device.metrics", "Device tracking"),
        ("com.amazon.tv.fw.metrics", "TV tracking"), ("com.amazon.wirelessmetrics.service", "Wi-Fi tracking"),
        ("com.amazon.perfcollection", "Performance data collection"), ("com.amazon.device.logmanager", "Log uploads"),
        ("com.amazon.dp.logger", "Log collection"), ("com.amazon.device.crashmanager", "Crash report uploads"),
        ("com.amazon.hybridadidservice", "Advertising ID"), ("com.amazon.ftvads.deeplinking", "Ad links"),
        ("com.amazon.device.sale.service", "Device sale offers"), ("com.amazon.sneakpeek", "Content promos"),
        ("com.amazon.storm.lightning.tutorial", "Remote tutorial"), ("com.amazon.tmm.tutorial", "Tutorial"),
        ("com.amazon.tv.releasenotes", "Release notes"), ("com.amazon.ods.kindleconnect", "Kindle support"),
        ("com.android.printspooler", "Printing"), ("com.android.dreams.basic", "Extra Android screensaver"),
    ]),
    (.amazon, [
        ("com.amazon.shoptv.client", "Amazon shopping"), ("com.amazon.shoptv.firetv.client", "Amazon shopping for Fire TV"),
        ("com.amazon.gamehub", "Amazon games"), ("com.amazon.minitv.android.app", "Amazon miniTV"),
        ("com.amazon.imdb.tv.android.app", "Freevee"), ("com.imdb.livingroom.firetv", "IMDb"),
        ("com.amazon.tahoe", "Amazon Kids"), ("com.amazon.cloud9", "Silk web browser"),
        ("com.amazon.bueller.photos", "Amazon Photos"), ("com.amazon.bueller.music", "Amazon Music"),
    ]),
    (.alexa, [
        ("com.amazon.vizzini", "Alexa voice"), ("com.amazon.alexamediaplayer.runtime.ftv", "Alexa media player"),
        ("com.amazon.alexa.externalmediaplayer.fireos", "Alexa media player (external)"),
        ("com.amazon.tv.alexaalerts", "Alexa alarms and timers"), ("com.amazon.tv.alexanotifications", "Alexa notifications"),
    ]),
].flatMap { (group: FixGroup, items: [(String, String)]) in
    items.map { Fix(package: $0.0, title: $0.1, group: group) }
}

let launcherPackage = "local.firefly.launcher", launcherName = "Firefly Home"

let animationKeys = ["window_animation_scale", "transition_animation_scale", "animator_duration_scale"]

/// What this app changed on one TV, so it can be undone.
struct TVRecord: Codable, Equatable {
    var name: String
    var disabled: [String] = []
    var settings: [String: String] = [:]
    var launcher: Bool?  // optional, so records from before the launcher existed still load
    var isEmpty: Bool { disabled.isEmpty && settings.isEmpty && launcher != true }
}

/// One file per TV, named by serial number: addresses repeat from house to house.
struct RecordStore: Sendable {
    let folder: URL
    static let standard = RecordStore(folder: URL.applicationSupportDirectory.appending(path: "Fire TV Monitor"))

    private func file(_ serial: String) -> URL { folder.appending(path: serial + ".json") }

    func load(_ serial: String, name: String) throws -> TVRecord {
        guard FileManager.default.fileExists(atPath: file(serial).path) else { return TVRecord(name: name) }
        return try JSONDecoder().decode(TVRecord.self, from: Data(contentsOf: file(serial)))
    }

    func save(_ record: TVRecord, for serial: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: file(serial), options: .atomic)
    }
}

struct Inspection {
    let serial, name, model, version: String
    let available: [Fix]
    let animationsOff: Bool
    let launcherInstalled, launcherOn: Bool
    var record: TVRecord
}

/// Looks at one TV, turns things off, and puts them back.
struct Fixer {
    let tv: any Shell
    var store = RecordStore.standard

    /// Keeps going when Fire OS refuses a command; every change is checked by reading it back.
    @discardableResult
    private func attempt(_ command: String) async throws -> String {
        try await read(command + " 2>&1; true")
    }

    private func read(_ command: String) async throws -> String {
        try await tv.shell(command).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func packages(_ flag: String) async throws -> Set<String> {
        let lines = try await read("pm list packages \(flag)").split(whereSeparator: \.isNewline)
        return Set(lines.compactMap {
            let s = $0.trimmingCharacters(in: .whitespaces)
            return s.hasPrefix("package:") ? String(s.dropFirst(8)) : nil
        })
    }

    private func serial() async throws -> String {
        let s = try await read("getprop ro.serialno")
        guard !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw TVError("This TV didn't report a serial number, so its changes couldn't be undone safely.")
        }
        return s
    }

    private func confirm(_ expected: String) async throws {
        guard try await serial() == expected else {
            throw TVError("A different TV is now at this address. Close this window and open Clean Up again.")
        }
    }

    func inspect() async throws -> Inspection {
        guard try await read("getprop ro.product.manufacturer") == "Amazon" else {
            throw TVError("This device isn't a Fire TV, so the cleanup is unavailable.")
        }
        let id = try await serial()
        let model = try await read("getprop ro.product.model")
        // Each of these takes the TV over a second, so they run together.
        async let allNow = packages(""), offNow = packages("-d"), installedNow = packages("-3")
        async let settingsNow = read("settings list global")
        async let keyboardNow = read("settings get secure default_input_method")
        let (all, off, installed) = try await (allNow, offNow, installedNow)
        let settings = Dictionary(try await settingsNow.split(whereSeparator: \.isNewline).compactMap { line in
            let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return pair.count == 2 ? (pair[0], pair[1]) : nil
        }, uniquingKeysWith: { $1 })
        let keyboard = try await keyboardNow.split(separator: "/").first.map(String.init)
        let name = settings["device_name"] ?? model
        let known = catalog.filter { all.contains($0.package) && !off.contains($0.package) }
        let others = installed.subtracting(off).subtracting(catalog.map(\.package)).filter { $0 != keyboard && $0 != launcherPackage }
            .map { Fix(package: $0, title: friendlyNames[$0] ?? $0, group: .installed) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let animationsOff = animationKeys.allSatisfy { settings[$0] == "0" }
        let launcherOn = all.contains(launcherPackage) ? try await launcherAllowed() : false
        return Inspection(serial: id, name: name, model: model,
                          version: try await read("getprop ro.build.version.name"),
                          available: known + others, animationsOff: animationsOff, launcherInstalled: all.contains(launcherPackage), launcherOn: launcherOn,
                          record: try store.load(id, name: name))
    }

    /// Returns what Fire OS refused to turn off.
    func apply(_ fixes: [Fix], animationsOff: Bool, clearCaches: Bool, to found: Inspection,
               progress: @MainActor (String) -> Void) async throws -> [String] {
        try await confirm(found.serial)
        var record = try store.load(found.serial, name: found.name)
        for (i, fix) in fixes.enumerated() {
            await progress("Turning off \(fix.title) (\(i + 1) of \(fixes.count))")
            // Saved first, so an interrupted cleanup can still be undone.
            if !record.disabled.contains(fix.package) { record.disabled.append(fix.package) }
            try store.save(record, for: found.serial)
            try await attempt("pm disable-user --user 0 \(fix.package)")
        }
        let off = try await packages("-d")
        var refused = fixes.filter { !off.contains($0.package) }
        record.disabled.removeAll { p in refused.contains { $0.package == p } }
        try store.save(record, for: found.serial)
        if animationsOff {
            await progress("Turning animations off")
            for key in animationKeys {
                let old = try await read("settings get global \(key)")
                if record.settings[key] == nil, old != "0" { record.settings[key] = old }
                try store.save(record, for: found.serial)
                try await attempt("settings put global \(key) 0")
                if try await read("settings get global \(key)") != "0" {
                    refused.append(Fix(package: key, title: "Animations (\(key))", group: .tracking))
                }
            }
        }
        if clearCaches {
            await progress("Clearing caches and closing background apps")
            try await attempt("pm trim-caches 999999999999")
            try await attempt("am kill-all")
        }
        return refused.map(\.title)
    }

    /// Whether the launcher may draw over Amazon's home screen, which it needs to answer the Home button.
    private func launcherAllowed() async throws -> Bool {
        try await read("appops get \(launcherPackage) SYSTEM_ALERT_WINDOW").contains("SYSTEM_ALERT_WINDOW: allow")
    }

    /// Returns true if an older copy had to be removed first, which resets its favorites.
    func installLauncher(_ apk: URL, on found: Inspection, progress: @MainActor (String) -> Void) async throws -> Bool {
        try await confirm(found.serial)
        var record = try store.load(found.serial, name: found.name)
        record.launcher = true
        try store.save(record, for: found.serial)
        await progress("Installing \(launcherName)")
        var output = try await tv.install(apk)
        let replaced = output.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE")
        if replaced {
            try await attempt("pm uninstall \(launcherPackage)")
            output = try await tv.install(apk)
        }
        guard output.contains("Success"), try await packages("").contains(launcherPackage) else {
            throw TVError("The TV refused to install \(launcherName): \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        await progress("Setting up the Home button")
        try await attempt("appops set \(launcherPackage) SYSTEM_ALERT_WINDOW allow")
        guard try await launcherAllowed() else {
            throw TVError("Fire OS refused to let \(launcherName) answer the Home button. You can still open it from your apps.")
        }
        // Android tells an app nothing, including Home presses, until it has been opened once.
        if try await attempt("am start -n \(launcherPackage)/.HomeActivity").contains("Error") {
            throw TVError("\(launcherName) is installed but didn't open. Open it once from your apps on the TV, or try again.")
        }
        return replaced
    }

    /// Removes only the launcher. Returns false if it is still there.
    func removeLauncher(from found: Inspection) async throws -> Bool {
        try await confirm(found.serial)
        try await attempt("pm uninstall \(launcherPackage)")
        guard try await !packages("").contains(launcherPackage) else { return false }
        var record = try store.load(found.serial, name: found.name)
        record.launcher = nil
        try store.save(record, for: found.serial)
        return true
    }

    /// Returns what could not be put back; those stay recorded for another try.
    func undo(_ found: Inspection, progress: @MainActor (String) -> Void) async throws -> [String] {
        try await confirm(found.serial)
        var record = try store.load(found.serial, name: found.name)
        if record.launcher == true {
            await progress("Removing \(launcherName)")
            if try await removeLauncher(from: found) { record.launcher = nil }
        }
        for (i, package) in record.disabled.enumerated() {
            await progress("Turning back on \(i + 1) of \(record.disabled.count)")
            try await attempt("pm enable \(package)")
        }
        let off = try await packages("-d")
        record.disabled.removeAll { !off.contains($0) }
        try store.save(record, for: found.serial)
        await progress("Restoring animations")
        for (key, old) in record.settings {
            try await attempt(old == "null" ? "settings delete global \(key)" : "settings put global \(key) \(old)")
            if try await read("settings get global \(key)") == old { record.settings[key] = nil }
        }
        try store.save(record, for: found.serial)
        return (record.launcher == true ? [launcherName] : []) + record.disabled + record.settings.keys.sorted()
    }
}
