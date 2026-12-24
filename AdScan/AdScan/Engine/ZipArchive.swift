import Foundation
import Compression

enum ZipError: LocalizedError {
    case notAZip
    case unsupported(String)
    case corrupt(String)
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .notAZip:
            return "The file is not a zip archive."
        case .unsupported(let message), .corrupt(let message), .tooLarge(let message):
            return message
        }
    }
}

struct ZipEntry {
    let name: String
    let method: UInt16
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let localHeaderOffset: UInt64
    let isDirectory: Bool

    var pathComponents: [String] {
        name.split(separator: "/").map(String.init)
    }
}

/// Small pure-Swift zip reader. It reads the central directory and inflates
/// files with Apple's Compression framework. No third-party code is used.
final class ZipArchive {
    let url: URL
    let entries: [ZipEntry]

    init(url: URL) throws {
        self.url = url
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let sizeNumber = attributes[.size] as? NSNumber, sizeNumber.uint64Value >= 22 else {
            throw ZipError.notAZip
        }
        let fileSize = sizeNumber.uint64Value
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let tailLength = Int(min(fileSize, 65_557))
        let tailStart = fileSize - UInt64(tailLength)
        try handle.seek(toOffset: tailStart)
        let tail = try ZipArchive.readExactly(handle, count: tailLength)
        let reader = ByteReader(tail)

        var eocdIndex: Int?
        if tailLength >= 22 {
            var i = tailLength - 22
            while i >= 0 {
                if reader.u32LE(i) == 0x0605_4B50 {
                    eocdIndex = i
                    break
                }
                i -= 1
            }
        }
        guard let eocd = eocdIndex else { throw ZipError.notAZip }

        var totalEntries = UInt64(reader.u16LE(eocd + 10) ?? 0)
        var cdSize = UInt64(reader.u32LE(eocd + 12) ?? 0)
        var cdOffset = UInt64(reader.u32LE(eocd + 16) ?? 0)

        if totalEntries == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            if eocd >= 20 {
                let locatorOffset = tailStart + UInt64(eocd) - 20
                try handle.seek(toOffset: locatorOffset)
                if let locator = try? ZipArchive.readExactly(handle, count: 20) {
                    let lr = ByteReader(locator)
                    if lr.u32LE(0) == 0x0706_4B50, let z64Offset = lr.u64LE(8) {
                        try handle.seek(toOffset: z64Offset)
                        if let z64 = try? ZipArchive.readExactly(handle, count: 56) {
                            let zr = ByteReader(z64)
                            if zr.u32LE(0) == 0x0606_4B50 {
                                totalEntries = zr.u64LE(32) ?? totalEntries
                                cdSize = zr.u64LE(40) ?? cdSize
                                cdOffset = zr.u64LE(48) ?? cdOffset
                            }
                        }
                    }
                }
            }
        }

        guard totalEntries <= 2_000_000,
              cdSize <= 512 * 1024 * 1024,
              cdOffset <= fileSize,
              cdSize <= fileSize - cdOffset else { throw ZipError.notAZip }

        try handle.seek(toOffset: cdOffset)
        let central = try ZipArchive.readExactly(handle, count: Int(cdSize))
        let cr = ByteReader(central)
        var cursor = 0
        var parsed: [ZipEntry] = []
        parsed.reserveCapacity(Int(min(totalEntries, 200_000)))

        for _ in 0..<totalEntries {
            guard cr.u32LE(cursor) == 0x0201_4B50,
                  let method = cr.u16LE(cursor + 10),
                  let compressed = cr.u32LE(cursor + 20),
                  let uncompressed = cr.u32LE(cursor + 24),
                  let nameLength = cr.u16LE(cursor + 28),
                  let extraLength = cr.u16LE(cursor + 30),
                  let commentLength = cr.u16LE(cursor + 32),
                  let localOffset = cr.u32LE(cursor + 42) else { throw ZipError.notAZip }

            let nameStart = cursor + 46
            let nameEnd = nameStart + Int(nameLength)
            let extraEnd = nameEnd + Int(extraLength)
            let next = extraEnd + Int(commentLength)
            guard next <= central.count, nameEnd <= central.count, extraEnd <= central.count else { throw ZipError.notAZip }

            let nameData = central.subdata(in: (central.startIndex + nameStart)..<(central.startIndex + nameEnd))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""

            var compressedSize = UInt64(compressed)
            var uncompressedSize = UInt64(uncompressed)
            var localHeaderOffset = UInt64(localOffset)

            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF || localHeaderOffset == 0xFFFF_FFFF {
                var extraCursor = nameEnd
                while extraCursor + 4 <= extraEnd {
                    guard let headerID = cr.u16LE(extraCursor), let dataSize = cr.u16LE(extraCursor + 2) else { break }
                    let dataStart = extraCursor + 4
                    let dataEnd = dataStart + Int(dataSize)
                    guard dataEnd <= extraEnd else { break }
                    if headerID == 0x0001 {
                        var p = dataStart
                        if uncompressedSize == 0xFFFF_FFFF, let value = cr.u64LE(p) { uncompressedSize = value; p += 8 }
                        if compressedSize == 0xFFFF_FFFF, let value = cr.u64LE(p) { compressedSize = value; p += 8 }
                        if localHeaderOffset == 0xFFFF_FFFF, let value = cr.u64LE(p) { localHeaderOffset = value; p += 8 }
                    }
                    extraCursor = dataEnd
                }
            }

            parsed.append(ZipEntry(name: name,
                                   method: method,
                                   compressedSize: compressedSize,
                                   uncompressedSize: uncompressedSize,
                                   localHeaderOffset: localHeaderOffset,
                                   isDirectory: name.hasSuffix("/")))
            cursor = next
        }
        self.entries = parsed
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let chunk = try handle.read(upToCount: count - data.count), !chunk.isEmpty else {
                throw ZipError.corrupt("Unexpected end of file.")
            }
            data.append(chunk)
        }
        return data
    }

    private func dataStart(for entry: ZipEntry, handle: FileHandle) throws -> UInt64 {
        guard entry.localHeaderOffset <= UInt64.max - 30 else { throw ZipError.corrupt("Bad zip entry.") }
        try handle.seek(toOffset: entry.localHeaderOffset)
        let header = try ZipArchive.readExactly(handle, count: 30)
        let hr = ByteReader(header)
        guard hr.u32LE(0) == 0x0403_4B50,
              let nameLength = hr.u16LE(26),
              let extraLength = hr.u16LE(28) else { throw ZipError.corrupt("Bad zip entry.") }
        guard entry.localHeaderOffset <= UInt64.max - 30 - UInt64(nameLength) - UInt64(extraLength) else {
            throw ZipError.corrupt("Bad zip entry.")
        }
        return entry.localHeaderOffset + 30 + UInt64(nameLength) + UInt64(extraLength)
    }

    /// Reads and inflates a small entry into memory.
    func data(for entry: ZipEntry, maxSize: Int = 64 * 1024 * 1024) throws -> Data {
        guard !entry.isDirectory else { return Data() }
        guard entry.uncompressedSize <= UInt64(maxSize) else { throw ZipError.tooLarge("A file in the IPA is too large to read.") }
        guard entry.compressedSize <= UInt64(maxSize) * 2 + 1024 else { throw ZipError.tooLarge("A file in the IPA is too large to read.") }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let start = try dataStart(for: entry, handle: handle)
        try handle.seek(toOffset: start)
        let compressed = try ZipArchive.readExactly(handle, count: Int(entry.compressedSize))

        switch entry.method {
        case 0:
            return compressed
        case 8:
            return try ZipArchive.inflate(compressed, maxSize: maxSize)
        default:
            throw ZipError.unsupported("This IPA uses an unsupported zip compression method.")
        }
    }

    /// Extracts an entry to a temporary file with bounded memory use.
    func extract(_ entry: ZipEntry, to destination: URL) throws {
        guard !entry.isDirectory else { return }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let start = try dataStart(for: entry, handle: handle)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        fm.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        switch entry.method {
        case 0:
            try handle.seek(toOffset: start)
            var remaining = entry.compressedSize
            while remaining > 0 {
                let toRead = Int(min(remaining, 256 * 1024))
                let chunk = try ZipArchive.readExactly(handle, count: toRead)
                try output.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
            }
        case 8:
            try handle.seek(toOffset: start)
            try ZipArchive.inflateStream(entry: entry, handle: handle, output: output)
        default:
            throw ZipError.unsupported("This IPA uses an unsupported zip compression method.")
        }
        try output.synchronize()
    }

    private static func inflate(_ input: Data, maxSize: Int) throws -> Data {
        if input.isEmpty { return Data() }
        let bufferSize = 64 * 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { dst.deallocate() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.corrupt("Could not unzip a file in the IPA.")
        }
        defer { compression_stream_destroy(streamPtr) }

        var output = Data()
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            streamPtr.pointee.src_ptr = base
            streamPtr.pointee.src_size = input.count
            while true {
                streamPtr.pointee.dst_ptr = dst
                streamPtr.pointee.dst_size = bufferSize
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufferSize - streamPtr.pointee.dst_size
                if produced > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: dst, count: produced))
                    if output.count > maxSize { throw ZipError.tooLarge("A file in the IPA is too large to read.") }
                }
                if status == COMPRESSION_STATUS_END { return }
                if status != COMPRESSION_STATUS_OK { throw ZipError.corrupt("Could not unzip a file in the IPA.") }
                if produced == 0 && streamPtr.pointee.src_size == 0 { throw ZipError.corrupt("Could not unzip a file in the IPA.") }
            }
        }
        return output
    }

    private static func inflateStream(entry: ZipEntry, handle: FileHandle, output: FileHandle) throws {
        let chunkSize = 256 * 1024
        let src = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { src.deallocate(); dst.deallocate() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.corrupt("Could not unzip a file in the IPA.")
        }
        defer { compression_stream_destroy(streamPtr) }

        streamPtr.pointee.src_ptr = UnsafePointer(src)
        streamPtr.pointee.src_size = 0
        var remaining = entry.compressedSize
        var totalWritten: UInt64 = 0
        let limit: UInt64 = 2_000_000_000

        while true {
            if streamPtr.pointee.src_size == 0 && remaining > 0 {
                let toRead = Int(min(remaining, UInt64(chunkSize)))
                let chunk = try readExactly(handle, count: toRead)
                remaining -= UInt64(chunk.count)
                chunk.copyBytes(to: src, count: chunk.count)
                streamPtr.pointee.src_ptr = UnsafePointer(src)
                streamPtr.pointee.src_size = chunk.count
            }
            streamPtr.pointee.dst_ptr = dst
            streamPtr.pointee.dst_size = chunkSize
            let flags = remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(streamPtr, flags)
            let produced = chunkSize - streamPtr.pointee.dst_size
            if produced > 0 {
                totalWritten += UInt64(produced)
                if totalWritten > limit { throw ZipError.tooLarge("A file in the IPA is too large to read.") }
                try output.write(contentsOf: Data(bytes: dst, count: produced))
            }
            if status == COMPRESSION_STATUS_END { break }
            if status != COMPRESSION_STATUS_OK { throw ZipError.corrupt("Could not unzip a file in the IPA.") }
            if produced == 0 && streamPtr.pointee.src_size == 0 && remaining == 0 {
                throw ZipError.corrupt("Could not unzip a file in the IPA.")
            }
        }
    }
}
