import Foundation
import Observation

struct FoundTV: Identifiable, Equatable {
    let address: String
    var name: String?
    var ready: Bool  // ADB Debugging is on
    var id: String { address }
}

/// The addresses to try: the 254 around this Mac's own one on each Wi-Fi or Ethernet network.
func neighbors(of ip: String) -> [String] {
    let parts = ip.split(separator: ".")
    guard parts.count == 4 else { return [] }
    let base = parts.dropLast().joined(separator: ".")
    return (1...254).map { "\(base).\($0)" }.filter { $0 != ip }
}

func localAddresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { item in
        guard let i = item?.pointee, let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
              String(cString: i.ifa_name).hasPrefix("en") else { return nil }
        return ipString(a)
    }.filter { !$0.hasPrefix("169.254.") }
}

private func ipString(_ a: UnsafePointer<sockaddr>) -> String? {
    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
    else { return nil }
    return String(cString: host)
}

/// Which of these accept connections on the port. Opens them together, in batches that fit
/// the file limit Mac apps get.
func openHosts(_ hosts: [String], port: UInt16, timeout: TimeInterval = 1.2) -> [String] {
    var found: [String] = []
    for start in stride(from: 0, to: hosts.count, by: 90) {
        var waiting: [Int32: String] = [:]
        for host in hosts[start..<min(start + 90, hosts.count)] {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            var to = sockaddr_in()
            to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            to.sin_family = sa_family_t(AF_INET)
            to.sin_port = port.bigEndian
            inet_pton(AF_INET, host, &to.sin_addr)
            let r = withUnsafePointer(to: &to) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if r == 0 { found.append(host); close(fd) }
            else if errno == EINPROGRESS { waiting[fd] = host }
            else { close(fd) }
        }
        let end = Date().addingTimeInterval(timeout)
        while !waiting.isEmpty, end.timeIntervalSinceNow > 0 {
            var fds = waiting.keys.map { pollfd(fd: $0, events: Int16(POLLOUT), revents: 0) }
            guard poll(&fds, nfds_t(fds.count), Int32(max(1, end.timeIntervalSinceNow * 1000))) > 0 else { break }
            for p in fds where p.revents != 0 {
                var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(p.fd, SOL_SOCKET, SO_ERROR, &error, &size)
                if error == 0, let host = waiting[p.fd] { found.append(host) }
                close(p.fd); waiting[p.fd] = nil
            }
        }
        waiting.keys.forEach { close($0) }
    }
    return found
}

/// Finds Fire TVs two ways: their own announcement (works with ADB Debugging off, gives the name)
/// and the ADB port.
@MainActor @Observable
final class Finder: NSObject {
    private(set) var tvs: [FoundTV] = []
    private(set) var searching = false
    @ObservationIgnored private let browser = NetServiceBrowser()
    @ObservationIgnored private var services: [NetService] = []

    func search() async {
        guard !searching else { return }
        searching = true
        tvs = []; services = []
        browser.delegate = self
        browser.searchForServices(ofType: "_amzn-wplay._tcp.", inDomain: "local.")
        async let announced: Void? = try? Task.sleep(for: .seconds(5))
        let open = await Task.detached { openHosts(localAddresses().flatMap(neighbors), port: 5555) }.value
        for ip in open { note(ip, name: nil, ready: true) }
        _ = await announced
        browser.stop()
        services = []
        searching = false
    }

    private func note(_ address: String, name: String?, ready: Bool) {
        if let i = tvs.firstIndex(where: { $0.address == address }) {
            tvs[i].name = name ?? tvs[i].name
            tvs[i].ready = tvs[i].ready || ready
        } else {
            tvs.append(FoundTV(address: address, name: name, ready: ready))
        }
    }

    fileprivate func add(_ s: NetService) { services.append(s); s.delegate = self; s.resolve(withTimeout: 4) }

    fileprivate func resolved(_ s: NetService) {
        let ip = s.addresses?.lazy.compactMap { data in
            data.withUnsafeBytes { raw -> String? in
                guard let a = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                      a.pointee.sa_family == UInt8(AF_INET) else { return nil }
                return ipString(a)
            }
        }.first
        guard let ip else { return }
        let name = s.txtRecordData().flatMap { NetService.dictionary(fromTXTRecord: $0)["n"] }
            .flatMap { String(data: $0, encoding: .utf8) }
        note(ip, name: name, ready: false)
    }
}

// Both delegates are called on the main thread, where the search was started.
extension Finder: NetServiceBrowserDelegate, NetServiceDelegate {
    nonisolated func netServiceBrowser(_ b: NetServiceBrowser, didFind s: NetService, moreComing: Bool) {
        MainActor.assumeIsolated { add(s) }
    }
    nonisolated func netServiceDidResolveAddress(_ s: NetService) {
        MainActor.assumeIsolated { resolved(s) }
    }
}
