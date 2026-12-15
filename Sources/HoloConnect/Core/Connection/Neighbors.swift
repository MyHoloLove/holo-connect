import Foundation

/// Where a phone is on the network now, by its hardware address. Routers hand out new IP addresses,
/// but a phone keeps the same hardware address on a network.
enum Neighbors {
    /// "2:0:b:ab:cd:e" and "02:00:0B:AB:CD:0E" are the same.
    static func normalize(_ mac: String) -> String {
        mac.lowercased().split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":")
    }

    /// The address a phone answers on, if the Mac has heard from it lately.
    static func address(of mac: String) async -> String? {
        guard let out = try? await Shell.run("/usr/sbin/arp", ["-an"], timeout: 5).out else { return nil }
        let wanted = normalize(mac)
        for line in out.split(whereSeparator: \.isNewline) {
            // ? (192.168.1.20) at 2:0:b:ab:cd:e on en0 ifscope [ethernet]
            guard let match = String(line).firstMatch(#"\((\d+\.\d+\.\d+\.\d+)\) at ([0-9a-fA-F:]+)"#), normalize(match[1]) == wanted else { continue }
            return match[0]
        }
        return nil
    }

    /// Sends every address on the phone's last network a single empty-handed packet, which makes
    /// the Mac ask who's there.
    static func stir(around address: String) async {
        let parts = address.split(separator: ".")
        guard parts.count == 4 else { return }
        let prefix = parts.prefix(3).joined(separator: ".")
        await Task.detached(priority: .utility) {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return }
            defer { close(fd) }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            for last in 1...254 {
                var to = sockaddr_in()
                to.sin_family = sa_family_t(AF_INET)
                to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                to.sin_port = UInt16(9).bigEndian // "discard"
                inet_pton(AF_INET, "\(prefix).\(last)", &to.sin_addr)
                var byte: UInt8 = 0
                _ = withUnsafePointer(to: &to) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, &byte, 1, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                if last % 32 == 0 { usleep(8_000) }
            }
            usleep(900_000)
        }.value
    }
}
