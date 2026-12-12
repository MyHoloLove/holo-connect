import Foundation
import ObjectiveC

/// Answers Bluetooth pairing requests the way current macOS expects.
///
/// On recent macOS, `IOBluetoothDevicePair.replyUserConfirmation(_:)` is a no-op: IOBluetooth logs
/// "UserConfirmationRequestReply no-op. Should be done at CB Layer", and bluetoothd times the
/// pairing out after 30 seconds. bluetoothd now delivers the request to a CoreBluetooth pairing
/// agent (`CBPairingAgent`), which IOBluetooth's coordinator forwards to `IOBluetoothDevicePair`.
/// The answer has to go back through that same agent with
/// `-[CBPairingAgent respondToPairingRequest:type:accept:data:]`. Its `data` is a dictionary of extra
/// message arguments (it's copied with `+[NSDictionary dictionaryWithDictionary:]`, so anything else
/// throws), and bluetoothd only accepts a code-comparison pairing when the code comes back in it
/// under `kCBMsgArgPairingPasskey`.
///
/// This bridge notes the agent, the phone's peer, the pairing type and the code when a request comes in,
/// so the user's click on Pair (or Cancel) can be sent where bluetoothd is waiting for it.
/// If any of these classes or methods are missing (older macOS), it does nothing and the
/// IOBluetooth reply, which works there, is used instead.
enum PairingAgentBridge {
    private struct Pending {
        let agent: AnyObject
        let peer: AnyObject
        let type: Int
        /// The code both devices show. bluetoothd requires it back with an accept
        /// ("Cannot accept passkey pairing request without passkey").
        let passkey: AnyObject?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: Pending?
    nonisolated(unsafe) private static var installed = false

    private static let requestSelector = NSSelectorFromString("pairingAgent:peerDidRequestPairing:type:passkey:")
    private static let respondSelector = NSSelectorFromString("respondToPairingRequest:type:accept:data:")
    private static let passkeyArgument = "kCBMsgArgPairingPasskey"

    /// Starts noting pairing requests. Safe to call more than once.
    static func install() {
        lock.lock(); defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        // The agent's delegate is IOBluetooth's coordinator, which forwards to the pairing object;
        // both implement the callback, so watch both.
        var hooked = 0
        for name in ["IOBluetoothCoreBluetoothCoordinator", "IOBluetoothDevicePair"] where hook(name) { hooked += 1 }
        if hooked == 0 {
            HandsFreeLog.write("pairing: CoreBluetooth agent not available, using IOBluetooth replies")
        }
    }

    private static func hook(_ className: String) -> Bool {
        guard let cls = NSClassFromString(className),
              let method = class_getInstanceMethod(cls, requestSelector) else { return false }
        // - (void)pairingAgent:(CBPairingAgent *)agent peerDidRequestPairing:(CBPeer *)peer
        //                 type:(NSInteger)type passkey:(NSNumber *)passkey
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject, AnyObject, Int, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let selector = requestSelector
        let replacement: @convention(block) (AnyObject, AnyObject, AnyObject, Int, AnyObject?) -> Void = {
            receiver, agent, peer, type, passkey in
            note(agent: agent, peer: peer, type: type, passkey: passkey)
            original(receiver, selector, agent, peer, type, passkey)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        return true
    }

    private static func note(agent: AnyObject, peer: AnyObject, type: Int, passkey: AnyObject?) {
        lock.lock()
        let isNew = pending.map { $0.agent !== agent || $0.peer !== peer || $0.type != type } ?? true
        // The same request can arrive twice (coordinator, then pairing object); keep its code.
        let code = passkey ?? (isNew ? nil : pending?.passkey)
        pending = Pending(agent: agent, peer: peer, type: type, passkey: code)
        lock.unlock()
        if isNew { HandsFreeLog.write("pairing: request received (type \(type), code \(passkey == nil ? "missing" : "included"))") }
    }

    /// Sends the user's answer to the waiting pairing request. `shownCode` is the code the app
    /// displayed, used only if the request itself didn't carry one.
    /// Returns false when there is no request to answer this way.
    @discardableResult
    static func respond(accept: Bool, shownCode: UInt32? = nil) -> Bool {
        lock.lock()
        let request = pending
        pending = nil
        lock.unlock()
        guard let request, request.agent.responds(to: respondSelector),
              let imp = request.agent.method(for: respondSelector) else { return false }
        // - (void)respondToPairingRequest:(CBPeer *)peer type:(NSInteger)type accept:(BOOL)accept data:(id)data
        typealias Respond = @convention(c) (AnyObject, Selector, AnyObject, Int, Bool, AnyObject?) -> Void
        // The code as a number: what the request carried, else the code the app showed.
        let code: NSNumber? = (request.passkey as? NSNumber)
            ?? (request.passkey as? String).flatMap { UInt32($0) }.map { NSNumber(value: $0) }
            ?? shownCode.map { NSNumber(value: $0) }
        let arguments: NSDictionary? = accept ? code.map { [passkeyArgument: $0] as NSDictionary } : nil
        if accept, code == nil {
            HandsFreeLog.write("pairing: no code to send back (request carried \(request.passkey.map { String(describing: type(of: $0)) } ?? "none"))")
        }
        unsafeBitCast(imp, to: Respond.self)(request.agent, respondSelector, request.peer, request.type, accept, arguments)
        HandsFreeLog.write("pairing: \(accept ? "accepted" : "declined") on this Mac")
        return true
    }

    /// Forgets a request that ended (finished, failed or was stopped).
    static func clear() {
        lock.lock(); pending = nil; lock.unlock()
    }
}
