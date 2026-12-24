import Foundation

enum SDKCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case ads = "Ads"
    case analytics = "Analytics"
    case attribution = "Attribution"
    case crash = "Crash"
    case social = "Social"

    var title: String { rawValue }

    var icon: String {
        switch self {
        case .ads: return "megaphone.fill"
        case .analytics: return "chart.bar.fill"
        case .attribution: return "point.3.connected.trianglepath.dotted"
        case .crash: return "exclamationmark.triangle.fill"
        case .social: return "person.2.fill"
        }
    }

    var order: Int {
        switch self {
        case .ads: return 0
        case .analytics: return 1
        case .attribution: return 2
        case .crash: return 3
        case .social: return 4
        }
    }
}

struct SDKEvidence: Codable, Hashable, Identifiable, Sendable {
    let kind: String
    let value: String

    var id: String { "\(kind)|\(value)" }
    var display: String { "\(kind): \(value)" }
}

struct SDKMatch: Codable, Hashable, Identifiable, Sendable {
    let sdkID: String
    let name: String
    let category: SDKCategory
    let vendor: String
    let evidence: [SDKEvidence]

    var id: String { sdkID }
}

struct DomainFinding: Codable, Hashable, Identifiable, Sendable {
    let domain: String
    let company: String
    let category: SDKCategory
    let count: Int
    let matchedDomain: String?
    /// "sdk" when the domain comes from a matched SDK signature; nil or "scan" for file hits.
    let source: String?

    init(domain: String, company: String, category: SDKCategory, count: Int, matchedDomain: String? = nil, source: String? = nil) {
        self.domain = domain
        self.company = company
        self.category = category
        self.count = count
        self.matchedDomain = matchedDomain
        self.source = source
    }

    var isFromSDKMatch: Bool { source == "sdk" }

    var id: String { domain }
}

struct CollectedDataType: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let linked: Bool?
    let tracking: Bool?
    let purposes: [String]

    var id: String { "\(name)|\(linked ?? false)|\(tracking ?? false)|\(purposes.joined(separator: ","))" }
}

struct AccessedAPI: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let reasons: [String]

    var id: String { "\(name)|\(reasons.joined(separator: ","))" }
}

struct PrivacyManifestSummary: Codable, Hashable, Identifiable, Sendable {
    let path: String
    let tracking: Bool
    let trackingDomains: [String]
    let collectedData: [CollectedDataType]
    let accessedAPIs: [AccessedAPI]

    var id: String { path }
}

struct ScanReport: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let scannedAt: Date
    let ipaFileName: String
    let appName: String
    let bundleID: String
    let version: String
    let build: String
    let minimumOS: String
    let iconFileName: String?
    let summaryLine: String
    let sdkMatches: [SDKMatch]
    let domains: [DomainFinding]
    let otherDomains: [String]
    let privacyManifests: [PrivacyManifestSummary]
    let linkedLibraries: [String]
    let entitlements: [String]
    let profileName: String?
    let teamID: String?
    let profileExpiration: String?
    let binaryEncrypted: Bool
    let binaryNote: String?
    let architectures: [String]
    let isFatBinary: Bool
    let classCount: Int
    let stringCount: Int

    var adCount: Int { sdkMatches.filter { $0.category == .ads }.count }
    var analyticsCount: Int { sdkMatches.filter { $0.category == .analytics }.count }
    var trackerDomainCount: Int { domains.count }

    func sdks(in category: SDKCategory) -> [SDKMatch] {
        sdkMatches.filter { $0.category == category }
    }

    func domains(in category: SDKCategory) -> [DomainFinding] {
        domains.filter { $0.category == category }
    }

    var exportableDomains: [String] {
        let names = Set(domains.map { $0.domain.lowercased() })
        return names.sorted()
    }
}

enum PrettyLabels {
    static func dataType(_ raw: String) -> String {
        humanize(strip(raw, prefix: "NSPrivacyCollectedDataType"))
    }

    static func collectedPurpose(_ raw: String) -> String {
        humanize(strip(raw, prefix: "NSPrivacyCollectedDataTypePurpose"))
    }

    static func accessedAPI(_ raw: String) -> String {
        humanize(strip(raw, prefix: "NSPrivacyAccessedAPICategory"))
    }

    private static func strip(_ raw: String, prefix: String) -> String {
        raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
    }

    static func humanize(_ identifier: String) -> String {
        guard !identifier.isEmpty else { return identifier }
        let chars = Array(identifier)
        var output = ""
        for index in chars.indices {
            let char = chars[index]
            if index > 0, char.isUppercase {
                let previous = chars[index - 1]
                let nextIsLower = index + 1 < chars.count && chars[index + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                    output.append(" ")
                }
            }
            output.append(char)
        }
        return output
    }
}

extension JSONEncoder {
    static var adscan: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var adscan: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
