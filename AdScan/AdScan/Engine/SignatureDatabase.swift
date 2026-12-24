import Foundation

struct SDKSignature: Decodable {
    let id: String
    let name: String
    let category: SDKCategory
    let vendor: String
    let frameworks: [String]?
    let libraries: [String]?
    let classPrefixes: [String]?
    let classNames: [String]?
    let strings: [String]?

    var frameworkList: [String] { frameworks ?? [] }
    var libraryList: [String] { libraries ?? [] }
    var prefixList: [String] { classPrefixes ?? [] }
    var classNameList: [String] { classNames ?? [] }
    var stringList: [String] { strings ?? [] }
}

struct SignatureDatabase: Decodable {
    let version: Int
    let sdks: [SDKSignature]

    static func load() throws -> SignatureDatabase {
        guard let url = Bundle.main.url(forResource: "signatures", withExtension: "json") else {
            throw DatabaseError.missing
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(SignatureDatabase.self, from: data)
    }
}

struct TrackerDomain: Decodable {
    let domain: String
    let company: String
    let category: SDKCategory
}

struct TrackerDatabase: Decodable {
    let version: Int
    let domains: [TrackerDomain]

    static func load() throws -> TrackerDatabase {
        guard let url = Bundle.main.url(forResource: "tracker_domains", withExtension: "json") else {
            throw DatabaseError.missing
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(TrackerDatabase.self, from: data)
    }
}

enum DatabaseError: LocalizedError {
    case missing

    var errorDescription: String? {
        "A built-in data file is missing from the app. Reinstall AdScan."
    }
}

final class TrackerRegistry {
    private let exact: [String: TrackerDomain]
    let entries: [TrackerDomain]

    init(database: TrackerDatabase) {
        var map: [String: TrackerDomain] = [:]
        for entry in database.domains {
            let key = TrackerRegistry.normalize(entry.domain)
            guard !key.isEmpty else { continue }
            map[key] = entry
        }
        self.exact = map
        self.entries = database.domains
    }

    private static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        while value.hasPrefix(".") { value.removeFirst() }
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// Matches the exact domain or any parent domain, so subdomains match too.
    /// For example api.applovin.com matches the signature domain applovin.com.
    func matchWithDomain(_ domain: String) -> (entry: TrackerDomain, matchedDomain: String)? {
        var labels = TrackerRegistry.normalize(domain).split(separator: ".").map(String.init)
        while labels.count >= 2 {
            let candidate = labels.joined(separator: ".")
            if let hit = exact[candidate] {
                return (hit, candidate)
            }
            labels.removeFirst()
        }
        return nil
    }

    func match(_ domain: String) -> TrackerDomain? {
        matchWithDomain(domain)?.entry
    }
}

enum DomainFilter {
    private static let suffixes: [String] = [
        "apple.com", "icloud.com", "me.com", "mac.com", "mzstatic.com", "aaplimg.com",
        "apple-cloudkit.com", "apple-mapkit.com", "cdn-apple.com", "apple-dns.net", "itunes.com",
        "apple.co", "apple.com.cn", "icloud-content.com", "akadns.net",
        "cloudflare.com", "cloudflare.net", "cloudfront.net", "akamai.net", "akamaihd.net",
        "akamaized.net", "akamai.com", "fastly.net", "fastly.com", "jsdelivr.net", "unpkg.com",
        "bootstrapcdn.com", "cdnjs.com", "fontawesome.com", "gstatic.com", "googleusercontent.com",
        "googleapis.com", "google.com", "googlesource.com", "github.com", "githubusercontent.com",
        "gitlab.com", "amazonaws.com", "cloudinary.com", "imgix.net", "twimg.com", "fbcdn.net",
        "tiktokcdn.com", "w3.org", "schema.org", "example.com", "example.org", "sentry-cdn.com"
    ]

    static func isAppleOrCDN(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        for suffix in suffixes where lower == suffix || lower.hasSuffix("." + suffix) {
            return true
        }
        return false
    }
}

struct LinkedLibrary {
    let raw: String
    let display: String
}

enum SDKMatcher {
    static func match(signatures: [SDKSignature],
                      linked: [LinkedLibrary],
                      frameworkFolders: [String],
                      classNames: [String],
                      stringsBlob: Data) -> [SDKMatch] {
        let lowercaseBlob = makeLowercase(stringsBlob)
        let classSet = Set(classNames.map { $0.lowercased() })
        let foldersLower = frameworkFolders.map { ($0, $0.lowercased()) }

        var matches: [SDKMatch] = []

        for signature in signatures {
            var evidence: [SDKEvidence] = []
            var seen = Set<String>()

            func addEvidence(_ kind: String, _ value: String) {
                guard evidence.count < 12 else { return }
                let key = "\(kind)|\(value)"
                guard !seen.contains(key) else { return }
                if kind == "framework", seen.contains("linked|\(value)") { return }
                seen.insert(key)
                evidence.append(SDKEvidence(kind: kind, value: value))
            }

            for framework in signature.frameworkList {
                let target = framework.lowercased()
                if let hit = linked.first(where: { $0.display.lowercased() == target }) {
                    addEvidence("linked", hit.display)
                } else if let hit = linked.first(where: { libraryMatches(linked: $0, target: target) }) {
                    addEvidence("linked", hit.display)
                } else if let folder = foldersLower.first(where: { $0.1 == target })?.0 {
                    addEvidence("framework", folder)
                }
            }

            for library in signature.libraryList {
                let target = library.lowercased()
                if let hit = linked.first(where: { libraryMatches(linked: $0, target: target) }) {
                    addEvidence("linked", hit.display)
                }
            }

            let prefixes = signature.prefixList.filter { !$0.isEmpty }
            let exactNames = Set(signature.classNameList.map { $0.lowercased() })
            var classHits = 0
            for name in classNames {
                if classHits >= 4 { break }
                if classSet.contains(name.lowercased()) || exactNames.contains(name.lowercased()) || prefixes.contains(where: { name.hasPrefix($0) }) {
                    addEvidence("class", name)
                    classHits += 1
                }
            }

            var stringHits = 0
            for pattern in signature.stringList {
                if stringHits >= 4 { break }
                let needle = Data(pattern.lowercased().utf8)
                guard !needle.isEmpty, needle.count <= lowercaseBlob.count else { continue }
                guard let found = lowercaseBlob.range(of: needle) else { continue }
                let text = evidenceString(blob: stringsBlob, lowercaseBlob: lowercaseBlob, matchRange: found, fallback: pattern)
                addEvidence("string", text)
                stringHits += 1
            }

            if !evidence.isEmpty {
                matches.append(SDKMatch(sdkID: signature.id,
                                        name: signature.name,
                                        category: signature.category,
                                        vendor: signature.vendor,
                                        evidence: evidence))
            }
        }

        matches.sort { lhs, rhs in
            if lhs.category.order != rhs.category.order { return lhs.category.order < rhs.category.order }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return matches
    }

    private static func libraryMatches(linked: LinkedLibrary, target: String) -> Bool {
        let display = linked.display.lowercased()
        let rawLast = linked.raw.split(separator: "/").last.map(String.init)?.lowercased() ?? ""
        var candidates = [display, rawLast]
        if display.hasSuffix(".dylib") { candidates.append(String(display.dropLast(6))) }
        if display.hasSuffix(".framework") { candidates.append(String(display.dropLast(10))) }
        if rawLast.hasSuffix(".dylib") { candidates.append(String(rawLast.dropLast(6))) }
        for candidate in candidates {
            var value = candidate
            if value.hasPrefix("lib") { value.removeFirst(3) }
            if value.hasSuffix(".dylib") { value.removeLast(6) }
            if value == target { return true }
        }
        return false
    }

    private static func makeLowercase(_ data: Data) -> Data {
        var copy = data
        copy.withUnsafeMutableBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            for index in 0..<buffer.count {
                let byte = buffer[index]
                if byte >= 65 && byte <= 90 { buffer[index] = byte + 32 }
            }
        }
        return copy
    }

    private static func evidenceString(blob: Data, lowercaseBlob: Data, matchRange: Range<Data.Index>, fallback: String) -> String {
        let offset = matchRange.lowerBound - lowercaseBlob.startIndex
        guard offset >= 0, offset < blob.count else { return fallback }
        let blobStart = blob.startIndex
        var lineStart = blobStart + offset
        var steps = 0
        while lineStart > blobStart, blob[lineStart - 1] != 0x0A, steps < 180 {
            lineStart -= 1
            steps += 1
        }
        var lineEnd = blobStart + offset
        steps = 0
        while lineEnd < blob.endIndex, blob[lineEnd] != 0x0A, steps < 500 {
            lineEnd += 1
            steps += 1
        }
        let line = String(decoding: blob[lineStart..<lineEnd], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return fallback }
        if line.count > 140 {
            return String(line.prefix(137)) + "..."
        }
        return line
    }
}
