import Foundation

/// Extracts printable ASCII strings from a binary file in chunks.
enum StringsExtractor {
    static let minStringLength = 4
    static let maxStringLength = 1024

    static func extract(from url: URL, byteBudget: Int) -> (blob: Data, count: Int) {
        var blob = Data()
        var count = 0
        guard byteBudget > 0, let handle = try? FileHandle(forReadingFrom: url) else { return (blob, count) }
        defer { try? handle.close() }

        var current: [UInt8] = []
        current.reserveCapacity(256)

        func flush() {
            if current.count >= minStringLength {
                blob.append(contentsOf: current)
                blob.append(0x0A)
                count += 1
            }
            current.removeAll(keepingCapacity: true)
        }

        while blob.count < byteBudget {
            let result = try? handle.read(upToCount: 256 * 1024)
            guard let chunk = result ?? nil, !chunk.isEmpty else { break }
            for byte in chunk {
                if byte >= 0x20 && byte <= 0x7E {
                    current.append(byte)
                    if current.count >= maxStringLength { flush() }
                } else if !current.isEmpty {
                    flush()
                }
                if blob.count >= byteBudget { break }
            }
        }
        flush()
        if blob.count > byteBudget { blob = Data(blob.prefix(byteBudget)) }
        return (blob, count)
    }
}
