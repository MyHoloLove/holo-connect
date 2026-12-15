import Foundation

/// A phone that has been connected before. It's remembered so it can be found again by itself.
struct KnownPhone: Codable, Identifiable, Hashable, Sendable {
    /// The phone's own serial number, the same over USB and Wi‑Fi.
    let id: String
    var info: DeviceInfo
    var lastConnected: Date
    /// Where it was last reachable over Wi‑Fi.
    var address: String?
    var port: UInt16?
    /// Its hardware address on that network, to find it again under a new IP address.
    var mac: String?
    /// Connect to it whenever it's around.
    var connectsAutomatically = true

    var name: String { info.displayName }
}

/// The saved phones, most recent first.
enum KnownPhones {
    private static let key = "phones.known"

    static func load() -> [KnownPhone] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([KnownPhone].self, from: data)) ?? []
    }

    static func save(_ phones: [KnownPhone]) {
        guard let data = try? JSONEncoder().encode(phones) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
