import Foundation
import Network

/// Asks an address whether anything is listening, without adb (which can hang for ten seconds or
/// more on a phone that's asleep).
enum Probe {
    enum Answer: Equatable { 
        case open
        /// The phone is there, but nothing is listening: Wireless debugging is off.
        case refused
        case silent
    }

    static func check(_ host: String, _ port: UInt16, timeout: TimeInterval = 2) async -> Answer {
        guard let port = NWEndpoint.Port(rawValue: port) else { return .silent }
        return await check(.hostPort(host: NWEndpoint.Host(host), port: port), timeout: timeout).answer
    }

    /// Also says which address answered, for a service found by name.
    static func check(_ endpoint: NWEndpoint, timeout: TimeInterval) async -> (answer: Answer, host: String?, port: UInt16?) {
        let options = NWParameters.tcp
        (options.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        options.prohibitedInterfaceTypes = [.cellular]
        let connection = NWConnection(to: endpoint, using: options)
        let finished = Box(false)
        return await withCheckedContinuation { continuation in
            @Sendable func finish(_ answer: Answer, _ remote: NWEndpoint? = nil) {
                guard !finished.value else { return }
                finished.value = true
                connection.cancel()
                var host: String?, port: UInt16?
                if case .hostPort(let h, let p)? = remote {
                    host = "\(h)".split(separator: "%").first.map(String.init)
                    port = p.rawValue
                }
                continuation.resume(returning: (answer, host, port))
            }
            let queue = DispatchQueue(label: "holo.probe")
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.open, connection.currentPath?.remoteEndpoint)
                case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): finish(.refused)
                case .failed: finish(.silent)
                default: break // .waiting on a sleeping phone: give it until the timeout
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.silent) }
        }
    }
}

/// Listens for phones announcing themselves on the network. Android's Wireless debugging does, with
/// the phone's serial number in the name: "adb-a1b2c3-AbC".
@MainActor
final class PhoneFinder {
    struct Service: Hashable { let name: String; let endpoint: NWEndpoint }

    private(set) var services: [Service] = []
    /// macOS isn't letting the app look around the local network (Privacy & Security › Local Network).
    private(set) var isDenied = false
    var onChange: (() -> Void)?

    private var browsers: [String: NWBrowser] = [:]
    private var found: [String: [Service]] = [:]
    private static let types = ["_adb-tls-connect._tcp", "_adb._tcp"]

    func start() { for type in Self.types { browse(type) } }

    /// Starts over, e.g. after the Mac wakes or changes networks.
    func restart() {
        browsers.values.forEach { $0.cancel() }
        browsers.removeAll()
        found.removeAll()
        services = []
        start()
    }

    func services(for phoneID: String) -> [Service] {
        services.filter { $0.name == "adb-" + phoneID || $0.name.hasPrefix("adb-" + phoneID + "-") }
    }

    private func browse(_ type: String) {
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: NWParameters())
        browsers[type] = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { result -> Service? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return Service(name: name, endpoint: result.endpoint)
            }
            MainActor.assumeIsolated { self?.update(type, list) }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browsers[type] === browser else { return }
                switch state {
                case .ready: self.setDenied(false)
                case .waiting(.dns(let code)), .failed(.dns(let code)):
                    if code == -65570 { self.setDenied(true) } // kDNSServiceErr_PolicyDenied
                    if case .failed = state { self.retry(type) }
                case .failed: self.retry(type)
                default: break
                }
            }
        }
        browser.start(queue: .main)
    }

    private func retry(_ type: String) {
        browsers[type]?.cancel()
        browsers[type] = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.browsers[type] == nil else { return }
            self.browse(type)
        }
    }

    private func setDenied(_ denied: Bool) {
        guard denied != isDenied else { return }
        isDenied = denied
        ConnectionLog.note(denied ? "macOS is blocking local network access" : "local network access is allowed")
        onChange?()
    }

    private func update(_ type: String, _ list: [Service]) {
        found[type] = list
        let all = found.values.flatMap { $0 }.sorted { $0.name < $1.name }
        guard all != services else { return }
        services = all
        ConnectionLog.note("on the network: \(all.isEmpty ? "no phones" : all.map(\.name).joined(separator: ", "))")
        onChange?()
    }
}
