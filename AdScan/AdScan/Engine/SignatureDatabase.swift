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
    var domains: [String]?

    var frameworkList: [String] { frameworks ?? [] }
    var libraryList: [String] { libraries ?? [] }
    var prefixList: [String] { classPrefixes ?? [] }
    var classNameList: [String] { classNames ?? [] }
    var stringList: [String] { strings ?? [] }
    var domainList: [String] { (domains ?? []).map { $0.lowercased() } }
}

struct SignatureDatabase: Decodable {
    let version: Int
    let sdks: [SDKSignature]

    /// Known tracker domains for every built-in SDK signature.
    static let sdkDomains: [String: [String]] = [
        "google-mobile-ads": ["doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com", "googleads.g.doubleclick.net", "2mdn.net"],
        "google-ima": ["imasdk.googleapis.com", "doubleclick.net", "googlesyndication.com"],
        "fb-audience-network": ["an.facebook.com", "facebook.com", "facebook.net"],
        "facebook-sdk": ["graph.facebook.com", "connect.facebook.net", "facebook.com"],
        "applovin": ["applovin.com", "applvn.com"],
        "unity-ads": ["unityads.unity3d.com", "unity3d.com"],
        "ironsource-levelplay": ["ironsrc.mobi", "supersonicads.com", "levelplay.com"],
        "vungle": ["vungle.com"],
        "chartboost": ["chartboost.com"],
        "tapjoy": ["tapjoy.com"],
        "mintegral": ["mintegral.com", "mintegral.net"],
        "pangle": ["pangleglobal.com", "csjplatform.com", "pangle.io"],
        "inmobi": ["inmobi.com"],
        "criteo": ["criteo.com", "criteo.net"],
        "amazon-ads": ["amazon-adsystem.com", "mads.amazon.com", "aps.amazon.com"],
        "firebase-analytics": ["app-measurement.com", "firebaseinstallations.googleapis.com", "firebaselogging.googleapis.com", "firebaseremoteconfig.googleapis.com"],
        "google-analytics": ["google-analytics.com", "googletagmanager.com", "doubleclick.net"],
        "mixpanel": ["mixpanel.com"],
        "amplitude": ["amplitude.com"],
        "flurry": ["flurry.com"],
        "adjust": ["adjust.com", "adjust.io"],
        "appsflyer": ["appsflyer.com", "appsflyersdk.com"],
        "branch": ["branch.io", "app.link"],
        "kochava": ["kochava.com"],
        "segment": ["segment.io", "segment.com"],
        "sentry": ["sentry.io"],
        "firebase-crashlytics": ["crashlytics.com", "firebase-settings.crashlytics.com", "crashlyticsreports-pa.googleapis.com"],
        "bugsnag": ["bugsnag.com", "notify.bugsnag.com"],
        "datadog": ["datadoghq.com", "datadoghq.eu"],
        "onesignal": ["onesignal.com", "api.onesignal.com"]
    ]

    static func load() throws -> SignatureDatabase {
        guard let url = Bundle.main.url(forResource: "signatures", withExtension: "json") else {
            throw DatabaseError.missing
        }
        return try load(from: url)
    }

    static func load(from url: URL) throws -> SignatureDatabase {
        let data = try Data(contentsOf: url)
        let database = try JSONDecoder().decode(SignatureDatabase.self, from: data)
        var sdks = database.sdks
        for index in sdks.indices {
            if let domains = sdkDomains[sdks[index].id], !domains.isEmpty {
                sdks[index].domains = domains
            }
        }
        return SignatureDatabase(version: database.version, sdks: sdks)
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

    /// Normalizes a raw host or list entry: lowercase, no scheme, no path,
    /// no port, no leading wildcard or dot, no trailing dot.
    static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        if let colon = value.firstIndex(of: ":") { value = String(value[..<colon]) }
        while value.hasPrefix("*.") { value.removeFirst(2) }
        while value.hasPrefix(".") { value.removeFirst() }
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// Matches the exact domain or any parent domain, so subdomains match too.
    /// For example api.applovin.com matches the signature domain applovin.com.
    func matchWithDomain(_ domain: String) -> (entry: TrackerDomain, matchedDomain: String)? {
        let host = TrackerRegistry.normalize(domain)
        guard !host.isEmpty else { return nil }
        if let hit = exact[host] {
            return (hit, host)
        }
        var labels = host.split(separator: ".").map(String.init)
        while labels.count >= 2 {
            labels.removeFirst()
            let candidate = labels.joined(separator: ".")
            if let hit = exact[candidate], host.hasSuffix("." + candidate) {
                return (hit, candidate)
            }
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
                if classMatchesClassName(name, exactNames: exactNames, prefixes: prefixes) {
                    addEvidence("class", name)
                    classHits += 1
                }
            }

            var stringHits = 0
            for pattern in signature.stringList {
                if stringHits >= 4 { break }
                guard isDistinctiveStringPattern(pattern, exactNames: exactNames, prefixes: prefixes) else { continue }
                let isDomain = pattern.contains(".")
                let haystack = isDomain ? lowercaseBlob : stringsBlob
                guard let found = boundaryMatch(pattern: pattern, in: haystack, lowercase: isDomain) else { continue }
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

    /// Accepts only real SDK class names: an exact known class name or a clear SDK
    /// class prefix on the type name. Generic Swift bindings and module wrapper names
    /// are ignored so unrelated app classes do not create fake SDK matches.
    private static func classMatchesClassName(_ raw: String, exactNames: Set<String>, prefixes: [String]) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isWrapperClassName(name) else { return false }
        let typeName = name.split(separator: ".").last.map(String.init) ?? name
        let lowerName = name.lowercased()
        let lowerType = typeName.lowercased()
        if exactNames.contains(lowerName) || exactNames.contains(lowerType) { return true }
        for prefix in prefixes where !prefix.isEmpty {
            if typeName == prefix { return true }
            if typeName.hasPrefix(prefix) {
                if let next = typeName.dropFirst(prefix.count).first {
                    if next.isUppercase || next.isNumber || next == "_" { return true }
                }
            }
        }
        return false
    }

    private static func isWrapperClassName(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let markers = ["bindingsmodule", "bindings", "srlbuiltin", "loadhook", "generatedswift", "swiftbindings", "objcbindings", "swiftmodule"]
        for marker in markers where lower.contains(marker) { return true }
        let typeName = raw.split(separator: ".").last.map(String.init) ?? raw
        let segments = typeName.split(separator: "_").map { $0.lowercased() }
        if segments.count >= 2 {
            let wrappers: Set<String> = ["bindings", "bindingsmodule", "loadhook", "module", "generated", "wrapper", "srl", "srlbuiltinbindingsmodule", "srlbindingsmodule"]
            for segment in segments where wrappers.contains(segment) { return true }
            if segments.count >= 3 && typeName.count >= 36 { return true }
        }
        return false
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

    /// A string-only hit is proof of an SDK only when the pattern is a domain,
    /// a known class name or prefix, or a longer SDK-specific token. Short plain
    /// words are not enough.
    private static func isDistinctiveStringPattern(_ raw: String, exactNames: Set<String>, prefixes: [String]) -> Bool {
        let pattern = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }
        if pattern.contains(".") { return true }
        let lower = pattern.lowercased()
        if exactNames.contains(lower) { return true }
        for prefix in prefixes where !prefix.isEmpty {
            let lowerPrefix = prefix.lowercased()
            if lower == lowerPrefix { return pattern.count >= 6 }
            if lower.hasPrefix(lowerPrefix) && pattern.count >= lowerPrefix.count + 2 { return true }
        }
        if pattern.contains("_") { return pattern.count >= 8 }
        return pattern.count >= 6
    }

    /// Finds the pattern only as a full token. Domain patterns ignore letter case;
    /// other patterns keep their case so random camelCase words do not match.
    private static func boundaryMatch(pattern: String, in blob: Data, lowercase: Bool) -> Range<Data.Index>? {
        let text = lowercase ? pattern.lowercased() : pattern
        let needle = Data(text.utf8)
        guard !needle.isEmpty, needle.count <= blob.count else { return nil }
        let isDomain = pattern.contains(".")
        var searchStart = blob.startIndex
        while searchStart < blob.endIndex {
            guard let found = blob.range(of: needle, options: [], in: searchStart..<blob.endIndex) else { return nil }
            let beforeOK: Bool
            if found.lowerBound > blob.startIndex {
                let before = blob[blob.index(before: found.lowerBound)]
                // A domain may be preceded by a dot (subdomain), but not by a label character.
                if isDomain {
                    let isLabelByte = isTokenByte(before, domain: false) || before == 45
                    beforeOK = !isLabelByte
                } else {
                    beforeOK = !isTokenByte(before, domain: false)
                }
            } else {
                beforeOK = true
            }
            let afterOK: Bool
            if found.upperBound < blob.endIndex {
                afterOK = !isTokenByte(blob[found.upperBound], domain: isDomain)
            } else {
                afterOK = true
            }
            if beforeOK && afterOK { return found }
            searchStart = blob.index(after: found.lowerBound)
        }
        return nil
    }

    private static func isTokenByte(_ byte: UInt8, domain: Bool) -> Bool {
        let isLetter = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
        let isDigit = byte >= 48 && byte <= 57
        if isLetter || isDigit || byte == 95 { return true }
        if domain && (byte == 46 || byte == 45) { return true }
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
