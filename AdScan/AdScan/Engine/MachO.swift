import Foundation

struct MachOInfo {
    var architectures: [String] = []
    var linkedLibraries: [String] = []
    var isEncrypted = false
    var isFat = false
    var classNames: [String] = []
    var isValid = false
    var has64Bit = false
}

/// Reads Mach-O headers, load commands, class name sections and class lists.
/// Supports thin and fat binaries, 32-bit and 64-bit.
enum MachOParser {
    static func parse(data: Data) -> MachOInfo {
        let reader = ByteReader(data)
        guard reader.count >= 28, let magicBE = reader.u32BE(0) else { return MachOInfo() }

        if magicBE == 0xCAFEBABE || magicBE == 0xBEBAFECA || magicBE == 0xCAFEBABF || magicBE == 0xBFBAFECA {
            let is64 = magicBE == 0xCAFEBABF || magicBE == 0xBFBAFECA
            let little = magicBE == 0xBEBAFECA || magicBE == 0xBFBAFECA
            return parseFat(reader: reader, littleEndian: little, is64: is64)
        }

        if let magicLE = reader.u32LE(0),
           magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE || magicLE == 0xCEFAEDFE || magicLE == 0xCFFAEDFE {
            let little = magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE
            let is64 = magicLE == 0xFEEDFACF || magicLE == 0xCFFAEDFE
            return parseThin(reader: reader, littleEndian: little, is64: is64)
        }
        return MachOInfo()
    }

    private static func parseFat(reader: ByteReader, littleEndian: Bool, is64: Bool) -> MachOInfo {
        guard let nfat = littleEndian ? reader.u32LE(4) : reader.u32BE(4), nfat > 0, nfat <= 64 else { return MachOInfo() }
        var result = MachOInfo()
        result.isFat = true
        var infos: [MachOInfo] = []
        let entrySize = is64 ? 32 : 20
        var cursor = 8
        for _ in 0..<Int(nfat) {
            defer { cursor += entrySize }
            var offset: UInt64
            var size: UInt64
            if is64 {
                offset = (littleEndian ? reader.u64LE(cursor + 8) : reader.u64BE(cursor + 8)) ?? 0
                size = (littleEndian ? reader.u64LE(cursor + 16) : reader.u64BE(cursor + 16)) ?? 0
            } else {
                offset = UInt64((littleEndian ? reader.u32LE(cursor + 8) : reader.u32BE(cursor + 8)) ?? 0)
                size = UInt64((littleEndian ? reader.u32LE(cursor + 12) : reader.u32BE(cursor + 12)) ?? 0)
            }
            guard size > 0, offset <= UInt64(reader.count), size <= UInt64(reader.count) - offset else { return MachOInfo() }
            guard let slice = reader.slice(Int(offset), Int(size)) else { return MachOInfo() }
            let sr = ByteReader(slice)
            guard let magic = sr.u32LE(0),
                  magic == 0xFEEDFACF || magic == 0xFEEDFACE || magic == 0xCEFAEDFE || magic == 0xCFFAEDFE else { continue }
            let little = magic == 0xFEEDFACF || magic == 0xFEEDFACE
            let thin64 = magic == 0xFEEDFACF || magic == 0xCFFAEDFE
            let info = parseThin(reader: sr, littleEndian: little, is64: thin64)
            if info.isValid { infos.append(info) }
        }
        guard !infos.isEmpty else { return MachOInfo() }
        result.isValid = true
        for info in infos {
            result.architectures.append(contentsOf: info.architectures)
            result.linkedLibraries.append(contentsOf: info.linkedLibraries)
            result.classNames.append(contentsOf: info.classNames)
            result.isEncrypted = result.isEncrypted || info.isEncrypted
            result.has64Bit = result.has64Bit || info.has64Bit
        }
        result.architectures = unique(result.architectures)
        result.linkedLibraries = unique(result.linkedLibraries)
        result.classNames = unique(result.classNames)
        return result
    }

    private struct SegmentMap {
        let vmaddr: UInt64
        let vmsize: UInt64
        let fileoff: UInt64
        let filesize: UInt64
    }

    private struct SectionRecord {
        let addr: UInt64
        let size: UInt64
        let offset: UInt64
    }

    private static func parseThin(reader: ByteReader, littleEndian: Bool, is64: Bool) -> MachOInfo {
        var info = MachOInfo()
        info.has64Bit = is64

        func u32(_ offset: Int) -> UInt32? { littleEndian ? reader.u32LE(offset) : reader.u32BE(offset) }
        func u64(_ offset: Int) -> UInt64? { littleEndian ? reader.u64LE(offset) : reader.u64BE(offset) }

        let headerSize = is64 ? 32 : 28
        guard reader.count >= headerSize,
              let cputype = u32(4),
              let ncmds = u32(16),
              let sizeofcmds = u32(20),
              ncmds <= 20_000,
              UInt64(headerSize) + UInt64(sizeofcmds) <= UInt64(reader.count) else { return info }

        let end = headerSize + Int(sizeofcmds)
        info.architectures = [architectureName(cputype)]
        info.isValid = true

        var segments: [SegmentMap] = []
        var classLists: [SectionRecord] = []
        var offset = headerSize

        for _ in 0..<Int(ncmds) {
            guard offset + 8 <= end, let cmd = u32(offset), let cmdsize = u32(offset + 4) else { break }
            let size = Int(cmdsize)
            guard size >= 8, offset + size <= end else { break }

            switch cmd {
            case 0x0C, 0x8000_0018, 0x8000_001F:
                if let nameOffset = u32(offset + 8) {
                    let strStart = offset + Int(nameOffset)
                    if strStart >= offset, strStart < offset + size,
                       let name = reader.cString(strStart, maxLength: min(4096, offset + size - strStart)),
                       !name.isEmpty {
                        info.linkedLibraries.append(name)
                    }
                }

            case 0x21, 0x2C:
                if let cryptid = u32(offset + 16), cryptid != 0 { info.isEncrypted = true }

            case 0x19:
                if is64,
                   let nsects = u32(offset + 64),
                   let vmaddr = u64(offset + 24),
                   let vmsize = u64(offset + 32),
                   let fileoff = u64(offset + 40),
                   let filesize = u64(offset + 48) {
                    segments.append(SegmentMap(vmaddr: vmaddr, vmsize: vmsize, fileoff: fileoff, filesize: filesize))
                    let sectionsStart = offset + 72
                    let count = Int(min(nsects, 4096))
                    if sectionsStart + count * 80 <= offset + size {
                        for index in 0..<count {
                            let s = sectionsStart + index * 80
                            let sectname = reader.fixedString(s, length: 16) ?? ""
                            guard let addr = u64(s + 32), let secSize = u64(s + 40), let secOffset = u32(s + 48) else { continue }
                            collectSection(sectname: sectname,
                                           size: secSize,
                                           offset: UInt64(secOffset),
                                           reader: reader,
                                           info: &info,
                                           classLists: &classLists)
                        }
                    }
                }

            case 0x1:
                if !is64,
                   let nsects = u32(offset + 48),
                   let vmaddr = u32(offset + 24),
                   let vmsize = u32(offset + 28),
                   let fileoff = u32(offset + 32),
                   let filesize = u32(offset + 36) {
                    segments.append(SegmentMap(vmaddr: UInt64(vmaddr), vmsize: UInt64(vmsize), fileoff: UInt64(fileoff), filesize: UInt64(filesize)))
                    let sectionsStart = offset + 56
                    let count = Int(min(nsects, 4096))
                    if sectionsStart + count * 68 <= offset + size {
                        for index in 0..<count {
                            let s = sectionsStart + index * 68
                            let sectname = reader.fixedString(s, length: 16) ?? ""
                            guard let addr = u32(s + 32), let secSize = u32(s + 36), let secOffset = u32(s + 40) else { continue }
                            collectSection(sectname: sectname,
                                           size: UInt64(secSize),
                                           offset: UInt64(secOffset),
                                           reader: reader,
                                           info: &info,
                                           classLists: &classLists)
                        }
                    }
                }

            default:
                break
            }
            offset += size
        }

        if is64, !info.isEncrypted, !classLists.isEmpty {
            info.classNames.append(contentsOf: resolveClassLists(classLists, segments: segments, reader: reader, littleEndian: littleEndian))
        }
        if info.isEncrypted {
            info.classNames = []
        }
        info.classNames = unique(info.classNames)
        return info
    }

    private static func collectSection(sectname: String,
                                       size: UInt64,
                                       offset: UInt64,
                                       reader: ByteReader,
                                       info: inout MachOInfo,
                                       classLists: inout [SectionRecord]) {
        if sectname == "__objc_classname" {
            let length = Int(min(size, 4 * 1024 * 1024))
            guard let data = reader.slice(Int(min(offset, UInt64(Int.max))), length) else { return }
            var current: [UInt8] = []
            current.reserveCapacity(64)
            func flush() {
                guard !current.isEmpty else { return }
                if current.count <= 200, isValidClassName(current) {
                    let name = String(decoding: current, as: UTF8.self)
                    if info.classNames.count < 12_000 { info.classNames.append(name) }
                }
                current.removeAll(keepingCapacity: true)
            }
            for byte in data {
                if byte == 0 {
                    flush()
                } else {
                    current.append(byte)
                    if current.count > 200 { flush() }
                }
            }
            flush()
        } else if sectname == "__objc_classlist" {
            if classLists.count < 64, size >= 8, size <= 2 * 1024 * 1024 {
                classLists.append(SectionRecord(addr: 0, size: size, offset: offset))
            }
        }
    }

    private static func isValidClassName(_ bytes: [UInt8]) -> Bool {
        guard let first = bytes.first else { return false }
        let firstScalar = UnicodeScalar(Int(first))
        guard firstScalar.properties.isAlphabetic || first == 95 else { return false }
        for byte in bytes {
            let isAlpha = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
            let isDigit = byte >= 48 && byte <= 57
            let allowed = isAlpha || isDigit || byte == 95 || byte == 36 || byte == 46
            if !allowed { return false }
        }
        return true
    }

    private static func resolveClassLists(_ sections: [SectionRecord],
                                          segments: [SegmentMap],
                                          reader: ByteReader,
                                          littleEndian: Bool) -> [String] {
        func u64(_ offset: Int) -> UInt64? { littleEndian ? reader.u64LE(offset) : reader.u64BE(offset) }
        func u32(_ offset: Int) -> UInt32? { littleEndian ? reader.u32LE(offset) : reader.u32BE(offset) }
        func fileOffset(forVM vm: UInt64) -> Int? {
            for segment in segments {
                if vm >= segment.vmaddr {
                    let delta = vm - segment.vmaddr
                    let backed = min(segment.vmsize, segment.filesize)
                    if delta < backed {
                        let fileOff = segment.fileoff + delta
                        if fileOff < UInt64(reader.count) { return Int(fileOff) }
                    }
                }
            }
            return nil
        }

        var names: [String] = []
        for section in sections {
            let count = Int(min(section.size / 8, 5000))
            for index in 0..<count {
                let entryFileOffset = section.offset + UInt64(index * 8)
                guard entryFileOffset < UInt64(reader.count), let classVM = u64(Int(entryFileOffset)) else { continue }
                guard let classFile = fileOffset(forVM: classVM), classFile + 40 <= reader.count else { continue }
                guard let dataPointer = u64(classFile + 32) else { continue }
                let roVM = dataPointer & ~UInt64(7)
                guard roVM != 0, let roFile = fileOffset(forVM: roVM), roFile + 32 <= reader.count else { continue }
                guard let namePointer = u64(roFile + 24), namePointer != 0, let nameFile = fileOffset(forVM: namePointer) else { continue }
                if let name = reader.cString(nameFile, maxLength: 200), !name.isEmpty, name.count <= 200 {
                    names.append(name)
                }
            }
        }
        return names
    }

    private static func architectureName(_ cputype: UInt32) -> String {
        switch cputype {
        case 0x0100_000C: return "arm64"
        case 0x0200_000C: return "arm64_32"
        case 0x0100_0007: return "x86_64"
        case 12: return "arm"
        case 7: return "i386"
        default: return String(format: "cpu-0x%x", cputype)
        }
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items where seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }
}
