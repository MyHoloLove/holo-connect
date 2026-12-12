import CoreGraphics
import Foundation

// Readers for Android's compiled resource formats (the same structures
// described in AOSP's ResourceTypes.h), enough to find an app's icon and label.

/// Bounds-checked little-endian reader. Malformed input reads as zeros instead of crashing.
struct Bytes {
    let raw: [UInt8]

    init(_ data: Data) { raw = [UInt8](data) }

    var count: Int { raw.count }

    func u8(_ o: Int) -> UInt8 {
        o >= 0 && o < raw.count ? raw[o] : 0
    }

    func u16(_ o: Int) -> UInt16 {
        guard o >= 0, o + 2 <= raw.count else { return 0 }
        let lo = UInt16(raw[o])
        let hi = UInt16(raw[o + 1])
        return lo | (hi << 8)
    }

    func u32(_ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= raw.count else { return 0 }
        let b0 = UInt32(raw[o])
        let b1 = UInt32(raw[o + 1]) << 8
        let b2 = UInt32(raw[o + 2]) << 16
        let b3 = UInt32(raw[o + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}

/// Res_value: a typed value inside compiled XML or the resource table.
struct ResValue {
    let type: UInt8
    let data: UInt32

    static let reference: UInt8 = 0x01
    static let attribute: UInt8 = 0x02
    static let string: UInt8 = 0x03
    static let float: UInt8 = 0x04
    static let dimension: UInt8 = 0x05
    static let fraction: UInt8 = 0x06
    static let dynamicReference: UInt8 = 0x07
    static let intDec: UInt8 = 0x10
    static let intHex: UInt8 = 0x11
    static let bool: UInt8 = 0x12

    var isReference: Bool { (type == Self.reference || type == Self.dynamicReference) && data != 0 }
    var isColor: Bool { type >= 0x1C && type <= 0x1F }

    /// Colors are stored as 0xAARRGGBB; RGB-only notations get full alpha.
    var argb: UInt32 { (type == 0x1D || type == 0x1F) ? (data | 0xFF00_0000) : data }

    /// Floats, dimensions (in their own unit, e.g. dp) and fractions (0.16 for 16%).
    var number: CGFloat? {
        switch type {
        case Self.float: return CGFloat(Float(bitPattern: data))
        case Self.dimension, Self.fraction: return CGFloat(Self.complexToFloat(data))
        case Self.intDec, Self.intHex: return CGFloat(Int32(bitPattern: data))
        default: return nil
        }
    }

    static func complexToFloat(_ data: UInt32) -> Float {
        let mantissa = Float(Int32(bitPattern: data & 0xFFFF_FF00))
        let multipliers: [Float] = [1.0 / 256, 1.0 / 32_768, 1.0 / 8_388_608, 1.0 / 2_147_483_648]
        return mantissa * multipliers[Int((data >> 4) & 3)]
    }
}

/// ResStringPool, decoded lazily one string at a time.
struct StringPool {
    private let bytes: Bytes
    private let offsetsStart: Int
    private let stringsStart: Int
    private let isUTF8: Bool
    let count: Int

    init?(_ bytes: Bytes, at offset: Int) {
        guard bytes.u16(offset) == 0x0001 else { return nil }
        self.bytes = bytes
        offsetsStart = offset + Int(bytes.u16(offset + 2))
        count = Int(bytes.u32(offset + 8))
        isUTF8 = bytes.u32(offset + 16) & 0x100 != 0
        stringsStart = offset + Int(bytes.u32(offset + 20))
    }

    func string(_ index: Int) -> String? {
        guard index >= 0, index < count else { return nil }
        var p = stringsStart + Int(bytes.u32(offsetsStart + index * 4))
        if isUTF8 {
            // UTF-16 length (skipped), then UTF-8 byte length, each 1 or 2 bytes.
            p += bytes.u8(p) & 0x80 != 0 ? 2 : 1
            var length = Int(bytes.u8(p))
            if length & 0x80 != 0 {
                length = ((length & 0x7F) << 8) | Int(bytes.u8(p + 1))
                p += 2
            } else {
                p += 1
            }
            guard p >= 0, p + length <= bytes.count else { return nil }
            return String(decoding: bytes.raw[p..<(p + length)], as: UTF8.self)
        } else {
            var length = Int(bytes.u16(p))
            if length & 0x8000 != 0 {
                length = ((length & 0x7FFF) << 16) | Int(bytes.u16(p + 2))
                p += 4
            } else {
                p += 2
            }
            guard p >= 0, p + length * 2 <= bytes.count else { return nil }
            var units: [UInt16] = []
            units.reserveCapacity(length)
            for i in 0..<length { units.append(bytes.u16(p + i * 2)) }
            return String(decoding: units, as: UTF16.self)
        }
    }
}

// MARK: - Binary XML (AndroidManifest.xml, res/*.xml)

struct XMLAttribute {
    let name: String
    let resourceID: UInt32
    let raw: String?
    let value: ResValue
}

struct XMLNode {
    let name: String
    let attributes: [XMLAttribute]
    var children: [XMLNode]

    /// Well-known android:attr IDs, used when an obfuscator strips attribute names.
    private static let knownIDs: [String: UInt32] = ["label": 0x0101_0001, "icon": 0x0101_0002]

    func attribute(_ name: String) -> XMLAttribute? {
        if let match = attributes.first(where: { $0.name == name }) { return match }
        guard let id = Self.knownIDs[name] else { return nil }
        return attributes.first { $0.resourceID == id }
    }

    func child(_ name: String) -> XMLNode? {
        children.first { $0.name == name }
    }
}

enum BinaryXML {
    static func parse(_ data: Data) -> XMLNode? {
        let b = Bytes(data)
        guard b.u16(0) == 0x0003 else { return nil }
        var offset = Int(b.u16(2))
        var pool: StringPool?
        var resourceMap: [UInt32] = []
        var stack: [XMLNode] = []
        var root: XMLNode?

        while offset + 8 <= b.count {
            let type = b.u16(offset)
            let headerSize = Int(b.u16(offset + 2))
            let size = Int(b.u32(offset + 4))
            guard size >= 8 else { break }

            switch type {
            case 0x0001:
                pool = StringPool(b, at: offset)
            case 0x0180:
                let n = max(0, (size - headerSize) / 4)
                resourceMap = (0..<n).map { b.u32(offset + headerSize + $0 * 4) }
            case 0x0102:
                let ext = offset + headerSize
                let nameIndex = Int(b.u32(ext + 4))
                let attrStart = Int(b.u16(ext + 8))
                let attrSize = max(20, Int(b.u16(ext + 10)))
                let attrCount = Int(b.u16(ext + 12))
                var attributes: [XMLAttribute] = []
                for i in 0..<attrCount {
                    let a = ext + attrStart + i * attrSize
                    let nameIdx = Int(b.u32(a + 4))
                    let rawIdx = b.u32(a + 8)
                    attributes.append(XMLAttribute(
                        name: pool?.string(nameIdx) ?? "",
                        resourceID: nameIdx < resourceMap.count ? resourceMap[nameIdx] : 0,
                        raw: rawIdx == 0xFFFF_FFFF ? nil : pool?.string(Int(rawIdx)),
                        value: ResValue(type: b.u8(a + 15), data: b.u32(a + 16))
                    ))
                }
                stack.append(XMLNode(name: pool?.string(nameIndex) ?? "", attributes: attributes, children: []))
            case 0x0103:
                if let element = stack.popLast() {
                    if stack.isEmpty { root = element } else { stack[stack.count - 1].children.append(element) }
                }
            default:
                break
            }
            offset += size
        }
        return root ?? stack.first
    }
}

// MARK: - resources.arsc

/// One APK's resource table, indexed by type chunk and read lazily.
final class ResourceTable {
    struct TypeChunk {
        let packageID: UInt8
        let typeID: UInt8
        let flags: UInt8
        let entryCount: Int
        let indexStart: Int
        let entriesStart: Int
        let density: UInt16
        let language: String
        let sdk: UInt16
    }

    let bytes: Bytes
    let strings: StringPool?
    let chunks: [TypeChunk]
    /// Which APK (base or split) this table came from; file paths resolve against it.
    let source: Int

    init?(_ data: Data, source: Int) {
        let bytes = Bytes(data)
        guard bytes.u16(0) == 0x0002 else { return nil }
        var offset = Int(bytes.u16(2))
        var pool: StringPool?
        var chunks: [TypeChunk] = []
        while offset + 8 <= bytes.count {
            let type = bytes.u16(offset)
            let size = Int(bytes.u32(offset + 4))
            guard size >= 8 else { break }
            if type == 0x0001, pool == nil {
                pool = StringPool(bytes, at: offset)
            } else if type == 0x0200 {
                chunks += Self.typeChunks(bytes, package: offset, size: size)
            }
            offset += size
        }
        self.bytes = bytes
        self.strings = pool
        self.chunks = chunks
        self.source = source
    }

    private static func typeChunks(_ b: Bytes, package: Int, size: Int) -> [TypeChunk] {
        let packageID = UInt8(truncatingIfNeeded: b.u32(package + 8))
        var offset = package + Int(b.u16(package + 2))
        let end = min(package + size, b.count)
        var result: [TypeChunk] = []
        while offset + 8 <= end {
            let type = b.u16(offset)
            let headerSize = Int(b.u16(offset + 2))
            let chunkSize = Int(b.u32(offset + 4))
            guard chunkSize >= 8 else { break }
            if type == 0x0201 {
                let config = offset + 20
                let configSize = Int(b.u32(config))
                let l0 = b.u8(config + 8)
                let l1 = b.u8(config + 9)
                let language: String
                if l0 == 0 { language = "" } else if l0 & 0x80 != 0 { language = "?" } else { language = String(decoding: [l0, l1], as: UTF8.self) }
                result.append(TypeChunk(
                    packageID: packageID,
                    typeID: b.u8(offset + 8),
                    flags: b.u8(offset + 9),
                    entryCount: Int(b.u32(offset + 12)),
                    indexStart: offset + headerSize,
                    entriesStart: offset + Int(b.u32(offset + 16)),
                    density: configSize >= 16 ? b.u16(config + 14) : 0,
                    language: language,
                    sdk: configSize >= 28 ? b.u16(config + 24) : 0
                ))
            }
            offset += chunkSize
        }
        return result
    }

    func values(for id: UInt32) -> [(chunk: TypeChunk, value: ResValue)] {
        let package = UInt8(id >> 24)
        let type = UInt8((id >> 16) & 0xFF)
        let index = Int(id & 0xFFFF)
        var result: [(TypeChunk, ResValue)] = []
        for chunk in chunks where chunk.typeID == type && chunk.packageID == package {
            guard let relative = entryOffset(chunk, index) else { continue }
            let entry = chunk.entriesStart + relative
            let flags = bytes.u16(entry + 2)
            if flags & 0x0008 != 0 {
                // Compact entry: the value's type lives in the flags' high byte.
                result.append((chunk, ResValue(type: UInt8(flags >> 8), data: bytes.u32(entry + 4))))
            } else if flags & 0x0001 == 0 {
                let value = entry + Int(bytes.u16(entry))
                result.append((chunk, ResValue(type: bytes.u8(value + 3), data: bytes.u32(value + 4))))
            }
        }
        return result
    }

    private func entryOffset(_ chunk: TypeChunk, _ index: Int) -> Int? {
        if chunk.flags & 0x01 != 0 {
            // Sparse: sorted (index, offset / 4) pairs.
            var lo = 0
            var hi = chunk.entryCount - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let p = chunk.indexStart + mid * 4
                let entryIndex = Int(bytes.u16(p))
                if entryIndex == index { return Int(bytes.u16(p + 2)) * 4 }
                if entryIndex < index { lo = mid + 1 } else { hi = mid - 1 }
            }
            return nil
        }
        guard index < chunk.entryCount else { return nil }
        if chunk.flags & 0x02 != 0 {
            let offset = bytes.u16(chunk.indexStart + index * 2)
            return offset == 0xFFFF ? nil : Int(offset) * 4
        }
        let offset = bytes.u32(chunk.indexStart + index * 4)
        return offset == 0xFFFF_FFFF ? nil : Int(offset)
    }
}

struct ResolvedValue {
    let value: ResValue
    let density: UInt16
    let language: String
    let sdk: UInt16
    let table: ResourceTable

    var string: String? {
        value.type == ResValue.string ? table.strings?.string(Int(value.data)) : nil
    }

    private var lowercasedPath: String { string?.lowercased() ?? "" }
    var isRasterFile: Bool { [".png", ".webp", ".jpg", ".jpeg"].contains { lowercasedPath.hasSuffix($0) } }
    var isXMLFile: Bool { lowercasedPath.hasSuffix(".xml") }

    /// Higher is sharper; anydpi/nodpi sort below real densities.
    var densityRank: Int {
        switch density {
        case 0: return 160
        case 0xFFFE, 0xFFFF: return 1
        default: return Int(density)
        }
    }
}

/// The base APK's table plus any split APKs' tables, queried together.
final class ResourceSet {
    let tables: [ResourceTable]

    init(_ tables: [ResourceTable]) { self.tables = tables }

    func resolve(_ id: UInt32) -> [ResolvedValue] {
        var id = id
        if id >> 24 == 0 { id |= 0x7F00_0000 } // dynamic reference to the app's own package
        return tables.flatMap { table in
            table.values(for: id).map {
                ResolvedValue(value: $0.value, density: $0.chunk.density, language: $0.chunk.language, sdk: $0.chunk.sdk, table: table)
            }
        }
    }

    /// Follows reference chains (aliases) down to concrete values.
    func concrete(_ id: UInt32, depth: Int = 0) -> [ResolvedValue] {
        guard depth < 6 else { return [] }
        var result: [ResolvedValue] = []
        for value in resolve(id) {
            if value.value.isReference {
                result += concrete(value.value.data, depth: depth + 1)
            } else {
                result.append(value)
            }
        }
        return result
    }

    func string(_ id: UInt32) -> String? {
        let values = concrete(id).filter { $0.value.type == ResValue.string }
        let preferred = Locale.current.language.languageCode?.identifier ?? "en"
        let pick = values.first { $0.language == preferred }
            ?? values.first { $0.language.isEmpty }
            ?? values.first { $0.language == "en" }
            ?? values.first
        return pick?.string
    }
}
