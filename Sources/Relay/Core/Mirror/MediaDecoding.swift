import AVFoundation
import CoreMedia
import Foundation

/// Turns scrcpy's Annex-B H.264 packets into CMSampleBuffers that
/// AVSampleBufferDisplayLayer decodes in hardware.
final class H264Assembler {
    private(set) var format: CMVideoFormatDescription?
    private var sps: [UInt8] = []
    private var pps: [UInt8] = []
    /// True when the decoder needs a key frame before it can show anything new.
    private(set) var formatChanged = false

    func sampleBuffer(for packet: MirrorConnection.VideoPacket) -> CMSampleBuffer? {
        let units = Self.nalUnits(in: [UInt8](packet.data))
        var frameUnits: [[UInt8]] = []
        for unit in units {
            guard let header = unit.first else { continue }
            switch header & 0x1F {
            case 7: sps = unit
            case 8: pps = unit
            default: frameUnits.append(unit)
            }
        }
        if !sps.isEmpty, !pps.isEmpty, packet.isConfig || units.contains(where: { ($0.first ?? 0) & 0x1F == 7 }) {
            updateFormat()
        }
        guard let format, !frameUnits.isEmpty, !packet.isConfig else { return nil }

        // Annex-B start codes → 4-byte big-endian lengths (AVCC).
        var avcc = [UInt8]()
        avcc.reserveCapacity(frameUnits.reduce(0) { $0 + $1.count + 4 })
        for unit in frameUnits {
            let n = UInt32(unit.count)
            avcc += [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
            avcc += unit
        }

        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: avcc.count, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard copied == noErr else { return nil }

        var sample: CMSampleBuffer?
        var size = avcc.count
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }

        // Show frames as soon as they're decoded: lowest possible latency.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !packet.isKeyFrame {
                CFDictionarySetValue(dictionary,
                                     Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }

    func consumeFormatChange() -> Bool {
        defer { formatChanged = false }
        return formatChanged
    }

    private func updateFormat() {
        var description: CMFormatDescription?
        let status = sps.withUnsafeBufferPointer { spsBuffer in
            pps.withUnsafeBufferPointer { ppsBuffer in
                let pointers = [spsBuffer.baseAddress!, ppsBuffer.baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        guard status == noErr, let description else { return }
        if let format, CMFormatDescriptionEqual(format, otherFormatDescription: description) { return }
        format = description
        formatChanged = true
    }

    /// Splits an Annex-B byte stream on 00 00 01 / 00 00 00 01 start codes.
    static func nalUnits(in bytes: [UInt8]) -> [[UInt8]] {
        var units: [[UInt8]] = []
        var start = -1
        var i = 0
        let n = bytes.count
        while i + 2 < n {
            if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                if start >= 0 {
                    var end = i
                    if end > start, bytes[end - 1] == 0 { end -= 1 } // 4-byte start code
                    if end > start { units.append(Array(bytes[start..<end])) }
                }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if start >= 0, start < n { units.append(Array(bytes[start..<n])) }
        if units.isEmpty, !bytes.isEmpty { units.append(bytes) } // already a bare NAL unit
        return units
    }
}

/// Plays scrcpy's raw audio (48 kHz, stereo, 16-bit little-endian PCM).
final class PCMPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    private let queued = Box(0)
    private let started = Box(false)
    private let lock = NSLock()

    init?() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return nil }
    }

    func enqueue(_ data: Data) {
        let frames = data.count / 4
        guard frames > 0 else { return }
        // Keep latency low: drop audio if more than ~200 ms is already waiting.
        guard queued.value < 9_600 else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            let left = channels[0], right = channels[1]
            for i in 0..<frames {
                left[i] = Float(Int16(littleEndian: samples[i * 2])) / 32_768
                right[i] = Float(Int16(littleEndian: samples[i * 2 + 1])) / 32_768
            }
        }
        lock.withLock { queued.value += frames }
        node.scheduleBuffer(buffer) { [queued, lock] in
            lock.withLock { queued.value -= frames }
        }
        // A short pre-roll (~40 ms) smooths out network jitter.
        if !started.value, queued.value >= 1_920 {
            started.value = true
            node.play()
        }
    }

    func stop() {
        node.stop()
        engine.stop()
    }
}
