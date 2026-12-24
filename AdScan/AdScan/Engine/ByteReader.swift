import Foundation

/// Safe little-endian and big-endian reads from a Data value.
struct ByteReader {
    let data: Data

    init(_ data: Data) {
        self.data = data
    }

    var count: Int { data.count }

    func byte(at offset: Int) -> UInt8? {
        guard offset >= 0, offset < data.count else { return nil }
        return data[data.startIndex + offset]
    }

    func u16LE(_ offset: Int) -> UInt16? {
        guard let a = byte(at: offset), let b = byte(at: offset + 1) else { return nil }
        return UInt16(a) | (UInt16(b) << 8)
    }

    func u32LE(_ offset: Int) -> UInt32? {
        guard let a = byte(at: offset), let b = byte(at: offset + 1),
              let c = byte(at: offset + 2), let d = byte(at: offset + 3) else { return nil }
        return UInt32(a) | (UInt32(b) << 8) | (UInt32(c) << 16) | (UInt32(d) << 24)
    }

    func u32BE(_ offset: Int) -> UInt32? {
        guard let a = byte(at: offset), let b = byte(at: offset + 1),
              let c = byte(at: offset + 2), let d = byte(at: offset + 3) else { return nil }
        return (UInt32(a) << 24) | (UInt32(b) << 16) | (UInt32(c) << 8) | UInt32(d)
    }

    func u64LE(_ offset: Int) -> UInt64? {
        guard let low = u32LE(offset), let high = u32LE(offset + 4) else { return nil }
        return UInt64(low) | (UInt64(high) << 32)
    }

    func u64BE(_ offset: Int) -> UInt64? {
        guard let high = u32BE(offset), let low = u32BE(offset + 4) else { return nil }
        return (UInt64(high) << 32) | UInt64(low)
    }

    func slice(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset <= data.count, length <= data.count - offset else { return nil }
        let start = data.startIndex + offset
        return data.subdata(in: start..<(start + length))
    }

    /// Fixed-width, zero-padded name, such as a Mach-O section name.
    func fixedString(_ offset: Int, length: Int) -> String? {
        guard let bytes = slice(offset, length) else { return nil }
        let trimmed = bytes.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self)
    }

    /// Null-terminated C string, limited to maxLength bytes.
    func cString(_ offset: Int, maxLength: Int = 4096) -> String? {
        guard offset >= 0, offset < data.count, maxLength > 0 else { return nil }
        var end = offset
        let limit = min(data.count, offset + maxLength)
        while end < limit, data[data.startIndex + end] != 0 { end += 1 }
        guard end > offset else { return "" }
        return String(decoding: data[(data.startIndex + offset)..<(data.startIndex + end)], as: UTF8.self)
    }
}
