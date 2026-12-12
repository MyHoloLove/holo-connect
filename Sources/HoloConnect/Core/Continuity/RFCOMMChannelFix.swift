@preconcurrency import IOBluetooth
import Foundation
import ObjectiveC

/// Works around IOBluetooth misreading the phone's hands-free channel on current macOS.
///
/// The phone's Hands-Free Audio Gateway record says `{ L2CAP }, { RFCOMM, 3 }`, but
/// `-[IOBluetoothSDPServiceRecord getRFCOMMChannelID:]` returns 1 for it (other records read
/// correctly). `IOBluetoothHandsFreeDevice` then opens RFCOMM channel 1, bluetoothd answers
/// "Can't find Service UUID for channel 1", the open fails, and the hands-free link never
/// reports back.
///
/// While a hands-free connection is being set up, this changes that one request
/// (`openRFCOMMChannelAsync:withChannelID:delegate:` to the phone, on the misread channel)
/// to the channel the record really holds. Nothing else is touched.
enum RFCOMMChannelFix {
    private struct Redirect {
        let address: String
        let from: BluetoothRFCOMMChannelID
        let to: BluetoothRFCOMMChannelID
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var redirect: Redirect?
    nonisolated(unsafe) private static var installed = false

    /// The RFCOMM channel in a service record's protocol descriptor list (attribute 0x0004).
    static func channel(in record: IOBluetoothSDPServiceRecord) -> BluetoothRFCOMMChannelID? {
        guard let protocols = record.getAttributeDataElement(0x0004)?.getArrayValue() as? [IOBluetoothSDPDataElement]
        else { return nil }
        let rfcomm = IOBluetoothSDPUUID(uuid16: 0x0003)
        for entry in protocols {
            guard let items = entry.getArrayValue() as? [IOBluetoothSDPDataElement], items.count >= 2,
                  let uuid = items[0].getUUIDValue(), uuid.isEqual(to: rfcomm),
                  let number = items[1].getNumberValue()?.intValue, (1...30).contains(number)
            else { continue }
            return BluetoothRFCOMMChannelID(number)
        }
        return nil
    }

    /// Until cleared, a request to open RFCOMM channel `from` on this device opens `to` instead.
    static func redirect(address: String, from: BluetoothRFCOMMChannelID, to: BluetoothRFCOMMChannelID) {
        install()
        lock.lock()
        redirect = Redirect(address: normalize(address), from: from, to: to)
        lock.unlock()
    }

    static func clear() {
        lock.lock(); redirect = nil; lock.unlock()
    }

    private static func normalize(_ address: String) -> String {
        address.uppercased().replacingOccurrences(of: ":", with: "-")
    }

    private static func install() {
        lock.lock(); defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        let selector = NSSelectorFromString("openRFCOMMChannelAsync:withChannelID:delegate:")
        guard let method = class_getInstanceMethod(IOBluetoothDevice.self, selector) else {
            HandsFreeLog.write("channel fix unavailable on this macOS")
            return
        }
        // - (IOReturn)openRFCOMMChannelAsync:(IOBluetoothRFCOMMChannel **)channel
        //                      withChannelID:(BluetoothRFCOMMChannelID)channelID delegate:(id)delegate
        typealias Original = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?, UInt8, AnyObject?) -> Int32
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (AnyObject, UnsafeMutableRawPointer?, UInt8, AnyObject?) -> Int32 = {
            device, channelOut, channelID, delegate in
            var channel = channelID
            lock.lock()
            let pending = redirect
            lock.unlock()
            if let pending, channelID == pending.from,
               let address = (device as? IOBluetoothDevice)?.addressString, normalize(address) == pending.address {
                channel = pending.to
                HandsFreeLog.write("opening hands-free channel \(pending.to) instead of \(channelID)")
            }
            return original(device, selector, channelOut, channel, delegate)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}
