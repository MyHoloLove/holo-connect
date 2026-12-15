import Foundation

/// Finds where Wireless debugging is listening on a phone that doesn't say.
///
/// Android picks a new port every time Wireless debugging comes on, and is supposed to announce it
/// on the network. Some phones stop announcing it. This asks the phone's ports directly, many at a
/// time, likeliest first, and recognizes adb by how it answers. It's only used on a saved phone
/// that's on the network and not where it was.
enum PortFinder {
    /// Where Android has been seen to put it, then the rest of its range.
    private static let ranges: [ClosedRange<UInt16>] = [37_000...46_999, 47_000...50_999, 32_768...36_999, 51_000...60_999]

    static func find(_ host: String) async -> UInt16? {
        await Task.detached(priority: .utility) { () -> UInt16? in
            var limit = rlimit()
            if getrlimit(RLIMIT_NOFILE, &limit) == 0, limit.rlim_cur < 4096 {
                limit.rlim_cur = min(4096, limit.rlim_max)
                setrlimit(RLIMIT_NOFILE, &limit)
            }
            for range in ranges {
                var found: UInt16?
                sweep(host, range) { port in
                    if Task.isCancelled { return true }
                    guard isADB(host, port) else { return false }
                    found = port
                    return true
                }
                if found != nil || Task.isCancelled { return found }
            }
            return nil
        }.value
    }

    private static func address(_ host: String, _ port: UInt16) -> sockaddr_in? {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_port = port.bigEndian
        return inet_pton(AF_INET, host, &address.sin_addr) == 1 ? address : nil
    }

    /// A non-blocking socket on its way to a port.
    private static func dial(_ host: String, _ port: UInt16) -> Int32? {
        guard var address = address(host, port) else { return nil }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if result == 0 || errno == EINPROGRESS { return fd }
        close(fd)
        return nil
    }

    /// Calls `visit` with each open port until it returns true. Closed ports often don't answer at
    /// all, so each gets time for one repeat, with hundreds under way at once.
    private static func sweep(_ host: String, _ ports: ClosedRange<UInt16>, visit: (UInt16) -> Bool) {
        struct Call { var port: UInt16; var until: UInt64 }
        let width = 900, patience: UInt64 = 1_300_000_000
        var next = Int(ports.lowerBound)
        var sockets: [pollfd] = [], calls: [Call] = []
        defer { sockets.forEach { close($0.fd) } }
        while next <= Int(ports.upperBound) || !sockets.isEmpty {
            var started = 0
            while sockets.count < width, next <= Int(ports.upperBound), started < 60 {
                let port = UInt16(next)
                next += 1
                started += 1
                guard let fd = dial(host, port) else { continue }
                sockets.append(pollfd(fd: fd, events: Int16(POLLOUT), revents: 0))
                calls.append(Call(port: port, until: DispatchTime.now().uptimeNanoseconds + patience))
            }
            _ = poll(&sockets, nfds_t(sockets.count), 10)
            let now = DispatchTime.now().uptimeNanoseconds
            var i = 0
            while i < sockets.count {
                var open = false
                if sockets[i].revents != 0 {
                    var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(sockets[i].fd, SOL_SOCKET, SO_ERROR, &error, &size)
                    open = error == 0
                } else if now < calls[i].until {
                    i += 1
                    continue
                }
                let port = calls[i].port
                close(sockets[i].fd)
                sockets.swapAt(i, sockets.count - 1); sockets.removeLast()
                calls.swapAt(i, calls.count - 1); calls.removeLast()
                if open, visit(port) { return }
            }
        }
    }

    /// Says hello the way adb does. The phone answers "STLS" or "AUTH" (or "CNXN").
    static func isADB(_ host: String, _ port: UInt16) -> Bool {
        guard let fd = dial(host, port) else { return false }
        defer { close(fd) }
        var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&wait, 1, 1500) > 0 else { return false }
        let banner = Array("host::".utf8) + [0]
        let command: UInt32 = 0x4E58_4E43 // CNXN
        let header: [UInt32] = [command, 0x0100_0001, 1 << 20, UInt32(banner.count), banner.reduce(0) { $0 + UInt32($1) }, command ^ 0xFFFF_FFFF]
        let message = header.flatMap { withUnsafeBytes(of: $0.littleEndian, Array.init) } + banner
        guard send(fd, message, message.count, 0) == message.count else { return false }
        wait.events = Int16(POLLIN)
        wait.revents = 0
        guard poll(&wait, 1, 2000) > 0 else { return false }
        var reply = [UInt8](repeating: 0, count: 4)
        guard recv(fd, &reply, 4, 0) == 4 else { return false }
        return ["STLS", "AUTH", "CNXN"].contains(String(decoding: reply, as: UTF8.self))
    }
}
