import Foundation
import IOKit
import IOKit.usb

/// A phone that's physically plugged in over USB, whether or not adb can talk to it.
struct USBPhone: Hashable, Sendable {
    let name: String
    let vendorID: Int
    let brand: Brand
    /// USB debugging is on: the phone offers adb's interface, whether or not adb has picked it up.
    let hasDebugging: Bool

    enum Brand: Sendable {
        case xiaomi, samsung, google, oneplus, oppo, vivo, motorola, huawei, sony, nothing, other
    }
}

/// Uses IOKit to find Android phones on the USB bus, so holo.connect can tell
/// "nothing plugged in" apart from "plugged in, but USB debugging is off".
enum USBDetector {
    private static let vendors: [Int: USBPhone.Brand] = [
        0x2717: .xiaomi, 0x04E8: .samsung, 0x18D1: .google, 0x2A70: .oneplus,
        0x22D9: .oppo, 0x2D95: .vivo, 0x22B8: .motorola, 0x12D1: .huawei,
        0x0FCE: .sony, 0x2B0E: .nothing, 0x1004: .other, 0x0BB4: .other,
        0x19D2: .other, 0x1EBF: .other, 0x0E8D: .other, 0x2A45: .other,
        0x17EF: .other, 0x05C6: .other, 0x1949: .other, 0x2916: .other,
    ]

    static func androidPhones() -> [USBPhone] {
        guard let matching = IOServiceMatching("IOUSBHostDevice") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var phones: [USBPhone] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let vendor = property(service, "idVendor") as? Int, let brand = vendors[vendor] else { continue }
            let product = (property(service, "USB Product Name") as? String)
                ?? (property(service, kUSBProductString) as? String)
                ?? "Android phone"
            phones.append(USBPhone(name: product, vendorID: vendor, brand: brand, hasDebugging: offersDebugging(service)))
        }
        return phones
    }

    /// What USB‑C is doing with something that's plugged in but not talking.
    enum Silence { 
        /// macOS is holding its data back, because nobody has clicked Allow ("Allow accessories to
        /// connect" in Privacy & Security).
        case blocked
        /// It may talk, but the data link never came up, e.g. because it was allowed after it was
        /// plugged in. Plugging it in again starts the link.
        case idle
    }

    static func silentCable() -> Silence? {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOPortTransportStateUSB2"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var silence: Silence?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if property(service, "Active") as? Bool == false {
                silence = property(service, "AuthorizationStatusDescription") as? String == "Unauthorized" ? .blocked : (silence ?? .idle)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return silence
    }

    /// adb's interface is "vendor specific" class 255, subclass 66, protocol 1.
    private static func offersDebugging(_ device: io_service_t) -> Bool {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(device, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            if property(entry, "bInterfaceClass") as? Int == 255, property(entry, "bInterfaceSubClass") as? Int == 66,
               property(entry, "bInterfaceProtocol") as? Int == 1 { return true }
        }
        return false
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

extension USBPhone.Brand {
    /// Where "tap the build number" lives on this brand.
    var developerOptionsHint: String {
        switch self {
        case .xiaomi: "Open Settings › About phone and tap OS version seven times."
        case .samsung: "Open Settings › About phone › Software information and tap Build number seven times."
        case .oneplus, .oppo: "Open Settings › About device › Version and tap Build number seven times."
        case .vivo: "Open Settings › About phone › Software version and tap it seven times."
        default: "Open Settings › About phone and tap Build number seven times."
        }
    }

    var usbDebuggingHint: String {
        switch self {
        case .xiaomi: "Open Settings › Additional settings › Developer options and turn on USB debugging, Install via USB, and USB debugging (Security settings). The last one lets you control the phone from your Mac."
        case .samsung: "Open Settings › Developer options (at the bottom) and turn on USB debugging."
        case .oneplus, .oppo, .vivo: "Open Settings › System settings › Developer options and turn on USB debugging."
        default: "Open Settings › System › Developer options and turn on USB debugging."
        }
    }
}

/// Says right away when something is plugged in or unplugged.
@MainActor
final class USBWatcher {
    var onChange: (() -> Void)?
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []

    func start() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        let callback: IOServiceMatchingCallback = { context, iterator in
            // Emptying the iterator arms the next notification.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            guard let context else { return }
            let watcher = Unmanaged<USBWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange?() }
        }
        for event in [kIOMatchedNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, event, IOServiceMatching("IOUSBHostDevice"), callback,
                                                   Unmanaged.passUnretained(self).toOpaque(), &iterator) == KERN_SUCCESS else { continue }
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            iterators.append(iterator)
        }
    }
}
