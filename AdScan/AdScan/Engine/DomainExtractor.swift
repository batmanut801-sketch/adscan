import Foundation

/// Finds domain names with a regular expression, then checks the labels and TLD.
enum DomainExtractor {
    private static let regex = try! NSRegularExpression(
        pattern: "(?i)(?<![A-Za-z0-9._-])((?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,24})(?![A-Za-z0-9_-])",
        options: []
    )

    private static let tlds: Set<String> = [
        "com", "net", "org", "io", "co", "ai", "info", "biz", "me", "tv", "cc", "us", "uk",
        "de", "fr", "ru", "cn", "jp", "ca", "au", "mobi", "link", "cloud", "site", "online",
        "tech", "store", "pro", "gg", "fm", "ly", "gl", "ws", "in", "br", "es", "it", "nl",
        "se", "ch", "eu", "kr", "tw", "hk", "sg", "mx", "ar", "cl", "pl", "tr", "id", "vn",
        "th", "my", "ph", "za", "ae", "il", "no", "fi", "dk", "at", "be", "cz", "pt", "gr",
        "ro", "hu", "ie", "nz", "xyz", "top", "club", "life", "world", "today", "zone",
        "space", "website", "news", "blog", "shop", "digital", "media", "agency", "solutions",
        "services", "network", "systems", "company", "email", "support", "host", "fun", "icu",
        "vip", "win", "bid", "loan", "click", "download", "review", "trade", "date", "party",
        "racing", "stream", "gdn", "ink", "art", "bar", "bet", "bio", "chat", "city", "design",
        "expert", "global", "group", "guide", "help", "home", "jobs", "legal", "market", "money",
        "plus", "pub", "report", "school", "science", "security", "software", "solar", "studio",
        "style", "team", "tips", "tools", "tours", "town", "toys", "trading", "training",
        "travel", "university", "ventures", "video", "vision", "vote", "watch", "wiki", "wine",
        "work", "works", "wow", "yoga", "dev"
    ]

    /// Scans text split into lines (the binary string blob uses newline separators).
    static func extract(fromBlob blob: Data, into counts: inout [String: Int], maxUnique: Int = 5000) {
        guard !blob.isEmpty else { return }
        let chunkSize = 512 * 1024
        var start = blob.startIndex
        let end = blob.endIndex
        while start < end {
            var chunkEnd = min(start + chunkSize, end)
            if chunkEnd < end {
                let searchEnd = min(chunkEnd + 65_536, end)
                if let newline = blob[chunkEnd..<searchEnd].firstIndex(of: 0x0A) {
                    chunkEnd = newline
                }
            }
            let chunk = blob[start..<chunkEnd]
            extract(fromText: String(decoding: chunk, as: UTF8.self), into: &counts, maxUnique: maxUnique)
            if chunkEnd >= end { break }
            start = blob.index(after: chunkEnd)
        }
    }

    /// Scans raw bytes: every printable ASCII run is a candidate string. Null bytes and
    /// other control bytes end a run, so both null-terminated UTF-8 and ASCII runs work.
    static func extractPrintableRuns(from data: Data, into counts: inout [String: Int], maxUnique: Int = 5000) {
        guard !data.isEmpty else { return }
        let maxRun = 4096
        var buffer: [UInt8] = []
        buffer.reserveCapacity(512)

        func flush() {
            if buffer.count >= 4 {
                let text = String(decoding: buffer, as: UTF8.self)
                extract(fromText: text, into: &counts, maxUnique: maxUnique)
            }
            buffer.removeAll(keepingCapacity: true)
        }

        for byte in data {
            if byte >= 0x20 && byte <= 0x7E {
                buffer.append(byte)
                if buffer.count >= maxRun { flush() }
            } else if !buffer.isEmpty {
                flush()
            }
        }
        flush()
    }

    static func extract(fromText text: String, into counts: inout [String: Int], maxUnique: Int = 5000) {
        guard !text.isEmpty else { return }
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, stop in
            guard let match else { return }
            let domain = ns.substring(with: match.range).lowercased()
            if isValidDomain(domain) {
                if counts[domain] == nil && counts.count >= maxUnique {
                    stop.pointee = true
                    return
                }
                counts[domain, default: 0] += 1
            }
        }
    }

    private static func isValidDomain(_ domain: String) -> Bool {
        guard !domain.isEmpty, domain.count <= 253, domain.contains(".") else { return false }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tlds.contains(String(tld)) else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, label.first != "-", label.last != "-" else { return false }
            for scalar in label.unicodeScalars {
                let isAlpha = (scalar.value >= 97 && scalar.value <= 122)
                let isDigit = (scalar.value >= 48 && scalar.value <= 57)
                if !isAlpha && !isDigit && scalar.value != 45 { return false }
            }
        }
        return true
    }
}
