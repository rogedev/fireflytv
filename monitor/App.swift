import Charts
import SwiftUI

@MainActor @Observable
final class Monitor {
    private(set) var history: [Sample] = []
    private(set) var apps: [TVApp] = []
    private(set) var appsUpdated: Date?
    private(set) var readingApps = false
    private(set) var error: String?
    private(set) var adb: ADB?
    private var ticks: CPUTicks?
    private var connected = false

    var latest: Sample? { history.last }

    /// Runs until the window closes or the address changes.
    func run(address: String) async {
        adb = nil; history = []; apps = []; appsUpdated = nil; error = nil; ticks = nil; connected = false
        guard let path = ADB.find() else {
            error = "adb isn't installed on this Mac. In Terminal, run: brew install android-platform-tools"
            return
        }
        let host = address.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { error = "No TV chosen yet. Click TVs to find one."; return }
        adb = ADB(path: path, address: host.contains(":") ? host : host + ":5555")
        async let totals: Void = pollTotals()
        async let list: Void = pollApps()
        _ = await (totals, list)
    }

    private func pollTotals() async {
        while !Task.isCancelled {
            guard let adb else { return }
            do {
                if !connected { try await adb.connect() }
                guard let (reading, now) = parseQuick(try await adb.shell(quickCommand)) else {
                    throw TVError("The TV sent a reading this app doesn't understand.")
                }
                if Task.isCancelled { return }
                var sample = reading
                sample.cpu = ticks.flatMap { cpuPercent(from: $0, to: now) }
                if let last = history.last {
                    sample.segment = last.segment + (sample.time.timeIntervalSince(last.time) > 15 ? 1 : 0)
                }
                ticks = now
                history.append(sample)
                if history.count > 1800 { history.removeFirst(history.count - 1800) }
                connected = true
                error = nil
            } catch {
                if Task.isCancelled { return }
                connected = false; ticks = nil
                self.error = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    // This reading triples the TV's processor load for about 7 seconds, which can delay the remote.
    // So it runs once after connecting; after that only the Refresh button repeats it.
    private func pollApps() async {
        while !Task.isCancelled {
            if appsUpdated != nil { return }
            if connected, NSApp.occlusionState.contains(.visible) { await refreshApps() }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func refreshApps() async {
        guard connected, !readingApps, let adb else { return }
        readingApps = true
        defer { readingApps = false }
        guard let text = try? await adb.shell("dumpsys meminfo"), adb.address == self.adb?.address else { return }
        let found = parseApps(text)
        if !found.isEmpty { apps = found; appsUpdated = Date() }
    }
}

extension Color {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255,
                           blue: Double(v & 255) / 255, alpha: 1)
        })
    }
    static let memory = pair(0x257de0, 0x338ced)
    static let swap = pair(0xf47230, 0xe76624)
}

struct Tile: View {
    let title: String, value: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

struct HistoryChart: View {
    let history: [Sample]
    let span: TimeInterval
    @State private var hover: Date?

    var body: some View {
        let end = history.last?.time ?? Date()
        let start = end.addingTimeInterval(-span)
        let recent = history.filter { $0.time >= start }
        // At most ~300 points, chosen by time so the line does not shimmer as it scrolls.
        let step = max(2, span / 300)
        let points = recent.enumerated().filter { i, s in
            i == 0 || i == recent.count - 1 || s.segment != recent[i - 1].segment
                || Int(s.time.timeIntervalSince1970 / step) != Int(recent[i - 1].time.timeIntervalSince1970 / step)
        }.map(\.element)
        let picked = hover.flatMap { h in
            recent.min { abs($0.time.timeIntervalSince(h)) < abs($1.time.timeIntervalSince(h)) }
        }
        Chart {
            ForEach(points) { s in
                LineMark(x: .value("Time", s.time), y: .value("MB", s.used),
                         series: .value("Line", "used\(s.segment)"))
                    .foregroundStyle(by: .value("Measure", "Memory in use"))
                LineMark(x: .value("Time", s.time), y: .value("MB", s.swap),
                         series: .value("Line", "swap\(s.segment)"))
                    .foregroundStyle(by: .value("Measure", "Swap used"))
            }
            if let s = picked {
                RuleMark(x: .value("Time", s.time)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                            Text("**\(s.used) MB** in use")
                            Text("**\(s.swap) MB** swap used")
                        }
                        .font(.callout).padding(8)
                        .background(.background, in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    }
            }
        }
        .chartForegroundStyleScale(["Memory in use": Color.memory, "Swap used": Color.swap])
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(1600, history.last?.total ?? 0))
        .chartYAxis {
            AxisMarks(values: .stride(by: 400)) { v in
                AxisGridLine()
                AxisValueLabel { if let mb = v.as(Int.self) { Text(verbatim: "\(mb) MB") } }
            }
        }
        .chartLegend(position: .top, alignment: .leading)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(.rect).onContinuousHover { phase in
                    guard case .active(let p) = phase, let plot = proxy.plotFrame else { hover = nil; return }
                    hover = proxy.value(atX: p.x - geo[plot].minX)
                }
            }
        }
        .accessibilityLabel("Memory in use and swap used over time")
    }
}

struct ContentView: View {
    let monitor: Monitor
    let finder: Finder
    @State private var choosing = false
    @State private var cleaning: ADB?
    @AppStorage("tvAddress") private var address = ""
    @AppStorage("span") private var span = 300.0
    @State private var order = [KeyPathComparator(\TVApp.mb, order: .reverse)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = monitor.error {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                    Spacer()
                    Button("Find TVs") { choosing = true }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            }
            tiles.opacity(monitor.error == nil ? 1 : 0.4)
            HStack {
                Text("Memory over time").font(.headline)
                Spacer()
                Picker("Show", selection: $span) {
                    Text("5 min").tag(300.0)
                    Text("15 min").tag(900.0)
                    Text("1 hour").tag(3600.0)
                }.pickerStyle(.segmented).fixedSize()
            }
            HistoryChart(history: monitor.history, span: span).frame(height: 210)
            HStack {
                Text("What's using memory").font(.headline)
                if monitor.readingApps { ProgressView().controlSize(.small) }
                if let updated = monitor.appsUpdated {
                    Text("Updated \(updated, format: .dateTime.hour().minute().second())").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await monitor.refreshApps() } }
                    .disabled(monitor.readingApps || monitor.error != nil)
                    .keyboardShortcut("r")
                    .help("Reads the list again; this keeps the TV busy for about 7 seconds")
            }
            table
            if hardwareMB > 0 {
                Text("Another \(Int(hardwareMB.rounded())) MB is set aside for the TV's video and graphics hardware. It isn't an app and can't be freed.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 680, minHeight: 640)
        .navigationTitle("Fire TV Monitor")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem { status }
            ToolbarItem {
                Button("TVs", systemImage: "tv") { choosing = true }.labelStyle(.titleAndIcon)
                    .help("Find and switch between Fire TVs on this Wi-Fi")
            }
            ToolbarItem {
                Button("Clean Up", systemImage: "sparkles") { cleaning = monitor.adb }.labelStyle(.titleAndIcon)
                    .disabled(monitor.latest == nil || monitor.error != nil)
                    .help("Choose what to turn off on this TV, or undo it")
            }
        }
        .sheet(isPresented: $choosing) { TVPicker(finder: finder, address: $address) }
        .sheet(item: $cleaning) { CleanUpSheet(adb: $0) }
        .task(id: address) { await monitor.run(address: address) }
        .task {
            if address.isEmpty { choosing = true } else { await finder.search() }
        }
    }

    private var subtitle: String {
        let name = finder.tvs.first { $0.address == host(address) }?.name ?? host(address)
        guard let s = monitor.latest else { return name }
        let up = Duration.seconds(s.uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow))
        return "\(name), on for \(up)"
    }

    @ViewBuilder private var status: some View {
        if monitor.error != nil {
            Label("Not connected", systemImage: "wifi.slash").labelStyle(.titleAndIcon).padding(.horizontal, 8)
        } else if let s = monitor.latest {
            let h = Health(s)
            Label {
                Text(h.rawValue)
            } icon: {
                Image(systemName: h == .healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(h == .healthy ? .green : h == .tight ? .yellow : .red)
            }.labelStyle(.titleAndIcon).padding(.horizontal, 8)
        } else {
            Text("Connecting…").padding(.horizontal, 8)
        }
    }

    private var tiles: some View {
        let s = monitor.latest
        return HStack(spacing: 12) {
            Tile(title: "Memory available", value: s.map { "\($0.available) MB" } ?? "–",
                 detail: s.map { "of \($0.total) MB" } ?? " ")
            Tile(title: "Memory in use", value: s.map { "\($0.used * 100 / max(1, $0.total))%" } ?? "–",
                 detail: s.map { "\($0.used) MB" } ?? " ")
            Tile(title: "Swap used", value: s.map { "\($0.swap) MB" } ?? "–",
                 detail: "Lower is better")
            Tile(title: "Processor", value: s?.cpu.map { "\($0)%" } ?? "–", detail: "Busy right now")
        }
    }

    private var hardwareMB: Double { monitor.apps.filter(\.isHardware).map(\.mb).reduce(0, +) }

    private var table: some View {
        let apps = monitor.apps.filter { !$0.isHardware }
        let top = apps.map(\.mb).max() ?? 1
        return Table(apps.sorted(using: order), sortOrder: $order) {
            TableColumn("App", value: \.name) { Text($0.name).help($0.package) }.width(min: 150, ideal: 200)
            TableColumn("Memory", value: \.mb) { app in
                HStack(spacing: 8) {
                    Text("\(app.mb, format: .number.precision(.fractionLength(app.mb < 10 ? 1 : 0))) MB")
                        .monospacedDigit().frame(width: 60, alignment: .trailing)
                    GeometryReader { g in
                        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                            .fill(Color.memory)
                            .frame(width: max(2, g.size.width * app.mb / top), height: 8)
                            .frame(maxHeight: .infinity)
                    }.accessibilityHidden(true)
                }
            }.width(min: 160, ideal: 220)
            TableColumn("Package", value: \.package) { Text($0.package).foregroundStyle(.secondary) }
            TableColumn("PID", value: \.pid) { Text(verbatim: "\($0.pid)").monospacedDigit() }.width(55)
        }
        .overlay {
            if monitor.apps.isEmpty {
                Text(monitor.error == nil ? "Reading the app list…" : "No app list yet").foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsView: View {
    @AppStorage("tvAddress") private var address = ""
    @State private var draft = ""
    var body: some View {
        Form {
            TextField("TV address", text: $draft, prompt: Text("192.168.1.20"))
                .onSubmit { address = draft }
            Text("On the TV: Settings → My Fire TV → About → Network.").foregroundStyle(.secondary)
            Button("Save") { address = draft }.disabled(draft == address)
        }
        .padding(20).frame(width: 380)
        .onAppear { draft = address }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

@main
struct FireTVMonitorApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var monitor = Monitor()
    @State private var finder = Finder()
    var body: some Scene {
        Window("Fire TV Monitor", id: "main") { ContentView(monitor: monitor, finder: finder) }
            .defaultSize(width: 820, height: 780)
        Settings { SettingsView() }
    }
}
