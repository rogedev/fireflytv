import Foundation

struct Sample: Identifiable {
    let time: Date
    let total, available, swapTotal, swap: Int  // MB
    let uptime: TimeInterval
    var cpu: Int?       // percent busy since the previous reading
    var segment = 0     // goes up after a gap, so the chart does not draw across it
    var id: Date { time }
    var used: Int { total - available }
}

struct TVApp: Identifiable, Hashable {
    let package: String
    let pid: Int
    let mb: Double
    var id: Int { pid }
    var name: String { friendlyNames[package] ?? package }
    /// Placeholders some TV makers run (others_cma_meminfo, mali_gop_meminfo) to account for memory
    /// set aside for video and graphics. They are not apps and it cannot be freed.
    var isHardware: Bool { package.hasSuffix("_meminfo") }
}

struct CPUTicks { let total, idle: Int }

let quickCommand = "cat /proc/meminfo; head -1 /proc/stat; cat /proc/uptime"

func parseQuick(_ text: String, at time: Date = Date()) -> (Sample, CPUTicks)? {
    var kb: [String: Int] = [:], ticks: CPUTicks?, uptime: Double?
    for line in text.split(whereSeparator: \.isNewline) {
        let w = line.split(separator: " ")
        guard let first = w.first else { continue }
        if first.hasSuffix(":"), w.count > 1 {
            kb[String(first.dropLast())] = Int(w[1])
        } else if first == "cpu" {
            let n = w.dropFirst().prefix(8).compactMap { Int($0) }
            if n.count >= 5 { ticks = CPUTicks(total: n.reduce(0, +), idle: n[3] + n[4]) }
        } else if w.count == 2, let up = Double(first) {
            uptime = up
        }
    }
    guard let total = kb["MemTotal"], let available = kb["MemAvailable"],
          let swapTotal = kb["SwapTotal"], let swapFree = kb["SwapFree"],
          let ticks, let uptime else { return nil }
    return (Sample(time: time, total: total / 1024, available: available / 1024,
                   swapTotal: swapTotal / 1024, swap: (swapTotal - swapFree) / 1024,
                   uptime: uptime), ticks)
}

func cpuPercent(from a: CPUTicks, to b: CPUTicks) -> Int? {
    guard b.total > a.total else { return nil }
    let idle = Double(b.idle - a.idle) / Double(b.total - a.total)
    return min(100, max(0, Int((100 * (1 - idle)).rounded())))
}

/// Reads the "by process" section of `dumpsys meminfo`.
func parseApps(_ text: String) -> [TVApp] {
    guard let start = text.range(of: "Total PSS by process:") else { return [] }
    let rest = text[start.upperBound...]
    let body = rest[..<(rest.range(of: "Total PSS by OOM")?.lowerBound ?? rest.endIndex)]
    return body.split(whereSeparator: \.isNewline).compactMap { line in
        let w = line.split(separator: " ")
        guard w.count >= 4, w[0].hasSuffix("K:"), w[2] == "(pid",
              let kb = Int(w[0].dropLast(2).replacingOccurrences(of: ",", with: "")),
              let pid = Int(w[3].filter(\.isNumber)) else { return nil }
        return TVApp(package: String(w[1]), pid: pid, mb: Double(kb) / 1024)
    }
}

enum Health: String {
    case healthy = "Memory looks healthy"
    case tight = "Memory is getting tight"
    case critical = "Memory is very tight"

    init(_ s: Sample) {
        let swap = s.swapTotal > 0 ? Double(s.swap) / Double(s.swapTotal) : 0
        self = s.available < 120 || swap > 0.7 ? .critical
            : s.available < 180 || swap > 0.4 ? .tight : .healthy
    }
}

struct TVError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Runs adb against one TV.
struct ADB: Sendable, Identifiable {
    var id: String { address }
    let path: String
    let address: String

    static func find() -> String? {
        let home = NSHomeDirectory()
        return ["\(home)/Library/Android/sdk/platform-tools/adb", "/opt/homebrew/bin/adb",
                "/usr/local/bin/adb"].first(where: FileManager.default.isExecutableFile(atPath:))
    }

    private func run(_ args: [String], timeout: TimeInterval = 30, capture: Bool = true) throws -> (Int32, String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = capture ? pipe : FileHandle.nullDevice
        p.standardError = capture ? pipe : FileHandle.nullDevice
        try p.run()
        let killer = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        defer { killer.cancel() }
        let data = capture ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(with: Result(catching: work)) }
        }
    }

    func connect() async throws {
        try await offMain {
            // Started without a pipe: the server outlives this call and would hold it open.
            _ = try run(["start-server"], capture: false)
            _ = try run(["connect", address], timeout: 10)
            let (code, out) = try run(["-s", address, "get-state"], timeout: 10)
            if code == 0, out.contains("device") { return }
            throw TVError(out.contains("unauthorized")
                ? "The TV is asking for permission. On the TV, choose “Always allow from this computer”, then OK."
                : "Can't reach the TV at \(address). Check that it's on and ADB Debugging is enabled.")
        }
    }

    func shell(_ command: String) async throws -> String {
        try await offMain {
            let (code, out) = try run(["-s", address, "shell", command])
            guard code == 0 else { throw TVError("Lost the connection to the TV.") }
            return out
        }
    }

    /// Returns what adb printed, including when the TV refuses the app.
    func install(_ apk: URL) async throws -> String {
        try await offMain { try run(["-s", address, "install", "-r", apk.path], timeout: 120).1 }
    }
}

let friendlyNames = [
    "com.amazon.firebat": "Prime Video", "com.amazon.avod": "Prime Video (playback)",
    "com.netflix.ninja": "Netflix", "com.disney.disneyplus": "Disney+", "com.hbo.hbonow": "HBO",
    "com.amazon.firetv.youtube": "YouTube", "com.crunchyroll.crunchyroid": "Crunchyroll",
    "com.spotify.tv.android": "Spotify", "com.calientetv": "Caliente TV",
    "tv.twitch.android.viewer": "Twitch", "com.univision.prendetv": "PrendeTV / ViX",
    "com.apple.atve.amazon.appletv": "Apple TV", "org.videolan.vlc": "VLC",
    "com.amazon.tv.launcher": "Amazon home screen", "local.firefly.launcher": "Firefly Home", "com.amazon.venezia": "Amazon Appstore",
    "com.amazon.vizzini": "Alexa voice", "com.amazon.tv.alexaalerts": "Alexa alarms",
    "com.amazon.alexamediaplayer.runtime.ftv": "Alexa media player",
    "com.amazon.alexa.externalmediaplayer.fireos": "Alexa media player (external)",
    "com.amazon.tv.livetv": "Live TV", "com.amazon.tv.settings.v2": "Settings",
    "com.amazon.tv.ime": "On-screen keyboard", "com.amazon.ftv.screensaver": "Screensaver",
    "com.amazon.device.services": "Amazon device services",
    "com.amazon.tv.devicecontrol": "Device control", "com.amazon.tv.quicksettings": "Quick settings",
    "com.amazon.client.metrics": "Amazon usage tracking", "system": "Fire OS system",
    "surfaceflinger": "Screen drawing", "tvos": "TV hardware service",
]
