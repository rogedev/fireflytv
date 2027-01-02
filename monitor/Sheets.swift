import SwiftUI

struct TVPicker: View {
    let finder: Finder
    @Binding var address: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Fire TVs on this Wi-Fi").font(.headline)
                if finder.searching { ProgressView().controlSize(.small) }
                Spacer()
                Button("Search Again") { Task { await finder.search() } }.disabled(finder.searching)
            }
            List(finder.tvs) { tv in
                HStack {
                    Image(systemName: "tv")
                    VStack(alignment: .leading) {
                        Text(tv.name ?? "Fire TV")
                        Text(tv.ready ? tv.address : "\(tv.address), ADB Debugging is off")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if host(address) == tv.address {
                        Label("Selected", systemImage: "checkmark").foregroundStyle(.secondary)
                    } else {
                        Button("Connect") { address = tv.address; dismiss() }.disabled(!tv.ready)
                    }
                }.padding(.vertical, 4)
            }
            .frame(height: 170)
            .overlay {
                if finder.tvs.isEmpty {
                    Text(finder.searching ? "Searching…"
                         : "No Fire TV found. Check that the TV is on and uses the same Wi-Fi as this Mac, and that System Settings → Privacy & Security → Local Network allows Fire TV Monitor.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            GroupBox("First time with a TV") {
                Text("""
                1. On the TV, open Settings → My Fire TV → About.
                2. Highlight the TV's name and press the center button 7 times.
                3. Go back, open Developer Options and turn on ADB Debugging.
                4. Search again here and connect. On the TV, choose “Always allow from this computer”, then OK.
                """).frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 520)
        .task { await finder.search() }
    }
}

func host(_ address: String) -> String { String(address.split(separator: ":").first ?? "") }

struct CleanUpSheet: View {
    let adb: ADB
    @Environment(\.dismiss) private var dismiss
    @State private var found: Inspection?
    @State private var chosen: Set<String> = []
    @State private var animationsOff = true
    @State private var clearCaches = true
    @State private var working: String?
    @State private var message: String?

    private var fixer: Fixer { Fixer(tv: adb) }
    private let launcherFile = Bundle.main.url(forResource: "launcher", withExtension: "apk")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(found.map { "Clean up \($0.name)" } ?? "Clean up").font(.headline)
                Text(found.map { "\($0.model), \($0.version)" } ?? adb.address).foregroundStyle(.secondary)
            }
            if let found {
                Form {
                    Section {
                        HStack {
                            Text(found.launcherOn ? "\(launcherName) is installed" : launcherName)
                            Spacer()
                            if found.launcherInstalled { Button("Remove") { run(removeLauncher) } }
                            if let launcherFile {
                                Button(found.launcherOn ? "Reinstall" : "Install Launcher") { run { try await install(launcherFile) } }
                            }
                        }
                    } header: { Text("Home screen") } footer: {
                        Text("Shows your apps without ads when you press Home. Amazon's home screen stays on the TV.")
                            .foregroundStyle(.secondary)
                    }
                    Section("Speed") {
                        Toggle(found.animationsOff ? "Animations are already off" : "Turn animations off", isOn: $animationsOff)
                            .disabled(found.animationsOff)
                        Toggle("Clear caches and close background apps", isOn: $clearCaches)
                    }
                    ForEach(FixGroup.allCases, id: \.self) { group in
                        let items = found.available.filter { $0.group == group }
                        if !items.isEmpty { section(group, items) }
                    }
                }
                .formStyle(.grouped)
                .disabled(working != nil)
            } else {
                Spacer()
                if message == nil { ProgressView("Looking at the TV…").frame(maxWidth: .infinity) }
                Spacer()
            }
            if let working {
                HStack { ProgressView().controlSize(.small); Text(working) }
            } else if let message {
                Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack {
                if let r = found?.record, !r.isEmpty {
                    Button("Undo All Changes") { run(undo) }
                        .help("Turns \(r.disabled.count) apps back on, restores animations and removes \(launcherName)")
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "Apply" : "Turn Off \(chosen.count) and Apply") { run(apply) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(found == nil || (chosen.isEmpty && !clearCaches && (!animationsOff || found!.animationsOff)))
            }
            .disabled(working != nil)
        }
        .padding(20).frame(width: 560, height: 640)
        .interactiveDismissDisabled(working != nil)
        .task { await inspect(selectDefaults: true) }
    }

    private func section(_ group: FixGroup, _ items: [Fix]) -> some View {
        Section {
            ForEach(items) { fix in
                Toggle(isOn: Binding(get: { chosen.contains(fix.package) },
                                     set: { if $0 { chosen.insert(fix.package) } else { chosen.remove(fix.package) } })) {
                    Text(fix.title)
                }.help(fix.package)
            }
        } header: {
            HStack {
                Text(group.rawValue)
                Spacer()
                let all = items.allSatisfy { chosen.contains($0.package) }
                Button(all ? "Select None" : "Select All") {
                    if all { chosen.subtract(items.map(\.package)) } else { chosen.formUnion(items.map(\.package)) }
                }.buttonStyle(.link)
            }
        } footer: { Text(group.note).foregroundStyle(.secondary) }
    }

    private func inspect(selectDefaults: Bool) async {
        do {
            let result = try await fixer.inspect()
            found = result
            chosen = selectDefaults ? Set(result.available.filter { $0.group == .tracking }.map(\.package)) : []
        } catch { message = error.localizedDescription }
    }

    private func run(_ job: @escaping () async throws -> String) {
        message = nil
        working = "Working…"
        Task {
            var outcome: String
            do { outcome = try await job() } catch { outcome = "Stopped: \(error.localizedDescription) Anything already changed can still be undone." }
            await inspect(selectDefaults: false)
            working = nil
            message = outcome
        }
    }

    private func apply() async throws -> String {
        guard let found else { return "" }
        let fixes = found.available.filter { chosen.contains($0.package) }
        let refused = try await fixer.apply(fixes, animationsOff: animationsOff && !found.animationsOff,
                                            clearCaches: clearCaches, to: found) { working = $0 }
        return refused.isEmpty ? "Done. Everything you chose was applied."
            : "Done, but Fire OS refused: \(refused.joined(separator: ", "))."
    }

    private func install(_ apk: URL) async throws -> String {
        guard let found else { return "" }
        let reset = try await fixer.installLauncher(apk, on: found) { working = $0 }
        return "Done. \(launcherName) is on the TV now. Press Home on the remote to come back to it."
            + (reset ? " Its favorites were reset." : "")
    }

    private func removeLauncher() async throws -> String {
        guard let found else { return "" }
        working = "Removing \(launcherName)"
        return try await fixer.removeLauncher(from: found) ? "\(launcherName) is removed. Home shows Amazon's screen again."
            : "The TV refused to remove \(launcherName)."
    }

    private func undo() async throws -> String {
        guard let found else { return "" }
        let left = try await fixer.undo(found) { working = $0 }
        return left.isEmpty ? "Everything this app changed is back to how it was. Cleared caches rebuild on their own."
            : "Could not restore: \(left.joined(separator: ", "))."
    }
}
