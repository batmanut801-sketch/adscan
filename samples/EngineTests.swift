import Foundation

enum TestFailure: Error, CustomStringConvertible {
    case failed(String)

    var description: String {
        switch self {
        case .failed(let message): return message
        }
    }
}

/// Offline checks for SDK-to-domain mapping, domain extraction and SDK class matching.
/// Usage: EngineTests <signatures.json> <tracker_domains.json> [test.ipa]
@main
struct EngineTests {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("usage: EngineTests signatures.json tracker_domains.json [test.ipa]")
            exit(2)
        }

        let signatures = try SignatureDatabase.load(from: URL(fileURLWithPath: args[1])).sdks
        let trackerData = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let trackerDatabase = try JSONDecoder().decode(TrackerDatabase.self, from: trackerData)
        let registry = TrackerRegistry(database: trackerDatabase)

        var failures: [String] = []

        // 1. Every SDK signature has tracker domains, and every domain maps to the bundled tracker list.
        if signatures.count != 30 {
            failures.append("expected 30 SDK signatures, got \(signatures.count)")
        }
        var totalDomains = 0
        for signature in signatures {
            let domains = signature.domainList
            if domains.isEmpty {
                failures.append("SDK \(signature.id) has no domains")
            }
            for domain in domains {
                totalDomains += 1
                if domain.isEmpty || domain.contains(" ") || !domain.contains(".") {
                    failures.append("SDK \(signature.id) has an invalid domain \(domain)")
                }
            }
        }
        let expected: [String: [String]] = [
            "amazon-ads": ["amazon-adsystem.com", "mads.amazon.com"],
            "google-mobile-ads": ["doubleclick.net", "googlesyndication.com", "googleadservices.com"],
            "google-ima": ["imasdk.googleapis.com", "doubleclick.net"],
            "fb-audience-network": ["an.facebook.com"],
            "facebook-sdk": ["facebook.com", "connect.facebook.net"],
            "firebase-analytics": ["app-measurement.com"],
            "appsflyer": ["appsflyer.com"],
            "adjust": ["adjust.com", "adjust.io"],
            "amplitude": ["amplitude.com"],
            "branch": ["branch.io", "app.link"],
            "firebase-crashlytics": ["crashlytics.com", "firebase-settings.crashlytics.com"],
            "sentry": ["sentry.io"],
            "onesignal": ["onesignal.com"],
            "applovin": ["applovin.com"],
        ]
        for (id, domains) in expected {
            guard let signature = signatures.first(where: { $0.id == id }) else {
                failures.append("missing SDK \(id)")
                continue
            }
            for domain in domains where !signature.domainList.contains(domain) {
                failures.append("SDK \(id) is missing domain \(domain)")
            }
        }
        if let hit = registry.matchWithDomain("api.applovin.com") {
            if hit.matchedDomain != "applovin.com" {
                failures.append("subdomain match returned \(hit.matchedDomain) instead of applovin.com")
            }
        } else {
            failures.append("api.applovin.com did not match applovin.com")
        }

        // 1b. Raw domains from files match parent tracker domains: subdomains, case, trailing dots, wildcards and ports.
        let rawSamples: [(String, String)] = [
            ("www.googletagmanager.com", "googletagmanager.com"),
            ("ssl.google-analytics.com", "google-analytics.com"),
            ("app-measurement.com", "app-measurement.com"),
            ("WWW.DoubleClick.NET.", "doubleclick.net"),
            ("*.doubleclick.net", "doubleclick.net"),
            ("doubleclick.net:443", "doubleclick.net"),
            ("https://ads.googlesyndication.com:443/x", "googlesyndication.com"),
        ]
        for (raw, expectedHost) in rawSamples {
            if let hit = registry.matchWithDomain(raw) {
                if hit.matchedDomain != expectedHost {
                    failures.append("raw domain \(raw) matched \(hit.matchedDomain) instead of \(expectedHost)")
                }
            } else {
                failures.append("raw domain \(raw) did not match \(expectedHost)")
            }
        }
        for rejected in ["notdoubleclick.net", "doubleclick.net.evil.com", "mydoubleclick.net"] where registry.matchWithDomain(rejected) != nil {
            failures.append("raw domain \(rejected) should not match a tracker domain")
        }

        // 2. Domain regex extraction from text and from null-terminated binary runs.
        var counts: [String: Int] = [:]
        DomainExtractor.extract(fromText: "See https://ads.example.com/v1 and graph.facebook.com and app-measurement.com/v1", into: &counts)
        for expectedDomain in ["ads.example.com", "graph.facebook.com", "app-measurement.com"] where counts[expectedDomain] == nil {
            failures.append("domain regex missed \(expectedDomain)")
        }
        var binary = Data()
        binary.append(contentsOf: Array("https://api.applovin.com/x".utf8))
        binary.append(0)
        binary.append(contentsOf: [0x00, 0xFF])
        binary.append(contentsOf: Array("connect.facebook.net".utf8))
        binary.append(0)
        var binaryCounts: [String: Int] = [:]
        DomainExtractor.extractPrintableRuns(from: binary, into: &binaryCounts)
        for expectedDomain in ["api.applovin.com", "connect.facebook.net"] where binaryCounts[expectedDomain] == nil {
            failures.append("binary domain extraction missed \(expectedDomain)")
        }

        // 3. SDK class matching must not match generic wrapper class names.
        let wrapperMatches = SDKMatcher.match(signatures: signatures,
                                              linked: [],
                                              frameworkFolders: [],
                                              classNames: ["Gmail_SRLBuiltInBindingsModule_SRLBindingsModule_Bindings_LoadHook"],
                                              stringsBlob: Data())
        if !wrapperMatches.isEmpty {
            failures.append("wrapper class name produced SDK matches: \(wrapperMatches.map(\.name))")
        }
        let realMatches = SDKMatcher.match(signatures: signatures,
                                           linked: [],
                                           frameworkFolders: [],
                                           classNames: ["GADBannerView"],
                                           stringsBlob: Data())
        if realMatches.map(\.sdkID) != ["google-mobile-ads"] {
            failures.append("GADBannerView matched \(realMatches.map(\.sdkID))")
        }

        // 3b. Weak string evidence must not create SDK matches; distinctive tokens still work.
        let weakStrings = Data("matchBadHeaders\nAdminMobileIosPrimes\nrandom app text".utf8)
        let weakMatches = SDKMatcher.match(signatures: signatures,
                                           linked: [],
                                           frameworkFolders: [],
                                           classNames: [],
                                           stringsBlob: weakStrings)
        if !weakMatches.isEmpty {
            failures.append("weak strings produced SDK matches: \(weakMatches.map(\.name))")
        }
        let strongStrings = Data("https://ssl.google-analytics.com/collect and InMobiSDK init".utf8)
        let strongMatches = SDKMatcher.match(signatures: signatures,
                                             linked: [],
                                             frameworkFolders: [],
                                             classNames: [],
                                             stringsBlob: strongStrings)
        if !strongMatches.contains(where: { $0.sdkID == "google-analytics" }) {
            failures.append("distinctive google-analytics domain string did not match")
        }
        if !strongMatches.contains(where: { $0.sdkID == "inmobi" }) {
            failures.append("distinctive InMobiSDK string did not match")
        }

        // 4. Optional real IPA domain extraction test.
        if args.count >= 4 {
            let ipaURL = URL(fileURLWithPath: args[3])
            let ipaResult = try extractDomains(fromIPA: ipaURL)
            print("Real IPA: \(ipaURL.lastPathComponent) resources=\(ipaResult.resources) binaries=\(ipaResult.binaries) domains=\(ipaResult.domains.count)")
            let sample = ipaResult.domains.keys.sorted().prefix(8).joined(separator: ", ")
            print("Sample domains: \(sample)")
            if ipaResult.domains.isEmpty {
                failures.append("no domains found in real IPA \(ipaURL.lastPathComponent)")
            }
        }

        if !failures.isEmpty {
            print("FAILURES:")
            for failure in failures {
                print(" - \(failure)")
            }
            exit(1)
        }
        print("OK: \(signatures.count) SDK signatures, \(totalDomains) SDK domains, domain matching, domain regex, class and string evidence tests passed.")
    }

    struct IPAExtractionResult {
        var resources: Int
        var binaries: Int
        var domains: [String: Int]
    }

    static func extractDomains(fromIPA url: URL) throws -> IPAExtractionResult {
        let archive = try ZipArchive(url: url)
        guard let infoEntry = archive.entries.first(where: { $0.name.hasPrefix("Payload/") && $0.name.hasSuffix(".app/Info.plist") }) else {
            throw TestFailure.failed("no Payload/*.app/Info.plist in \(url.lastPathComponent)")
        }
        let prefix = String(infoEntry.name.dropLast("Info.plist".count))
        let appEntries = archive.entries.filter { $0.name.hasPrefix(prefix) && !$0.isDirectory }
        guard let infoData = try? archive.data(for: infoEntry, maxSize: 16 * 1024 * 1024),
              let info = (try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil)) as? [String: Any] else {
            throw TestFailure.failed("Info.plist could not be read in \(url.lastPathComponent)")
        }
        let executableName = (info["CFBundleExecutable"] as? String)
            ?? prefix.split(separator: "/").last.map(String.init)
            ?? "App"

        var domains: [String: Int] = [:]
        var resources = 0
        let textExtensions: Set<String> = [
            "json", "js", "mjs", "ts", "html", "htm", "xhtml", "xml", "strings", "txt",
            "css", "csv", "yaml", "yml", "svg", "geojson", "map"
        ]
        let limit = 2 * 1024 * 1024

        for entry in appEntries {
            guard entry.uncompressedSize > 0, entry.uncompressedSize <= UInt64(limit) else { continue }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            if textExtensions.contains(ext), let data = try? archive.data(for: entry, maxSize: limit) {
                if let text = String(data: data, encoding: .utf8) {
                    DomainExtractor.extract(fromText: text, into: &domains)
                } else {
                    DomainExtractor.extractPrintableRuns(from: data, into: &domains)
                }
                resources += 1
            } else if (ext == "plist" || ext == "xcprivacy"),
                      let data = try? archive.data(for: entry, maxSize: limit),
                      let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                var values: [String] = []
                PlistHelpers.collectStrings(object, into: &values, limit: 2000)
                DomainExtractor.extract(fromText: values.joined(separator: "\n"), into: &domains)
                resources += 1
            }
        }

        // Main binary and framework binaries: only readable, non-encrypted Mach-O files give strings.
        var binaryEntries: [ZipEntry] = []
        if let mainEntry = appEntries.first(where: { $0.name == prefix + executableName }) {
            binaryEntries.append(mainEntry)
        }
        for entry in appEntries {
            let components = entry.name.split(separator: "/").map(String.init)
            guard components.count >= 3 else { continue }
            let last = components[components.count - 1]
            let parent = components[components.count - 2]
            if parent.hasSuffix(".framework"), last == String(parent.dropLast(10)) {
                binaryEntries.append(entry)
            }
        }
        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("adscan-engine-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        var binariesRead = 0
        var stringsBlob = Data()
        for (index, entry) in binaryEntries.prefix(40).enumerated() {
            let tempFile = tempDirectory.appendingPathComponent("binary-\(index)")
            guard let entryData = try? archive.data(for: entry, maxSize: 64 * 1024 * 1024) else { continue }
            try entryData.write(to: tempFile)
            let mach = MachOParser.parse(data: entryData)
            guard mach.isValid, !mach.isEncrypted else { continue }
            let extracted = StringsExtractor.extract(from: tempFile, byteBudget: 4 * 1024 * 1024)
            if !extracted.blob.isEmpty {
                if !stringsBlob.isEmpty { stringsBlob.append(0x0A) }
                stringsBlob.append(extracted.blob)
            }
            binariesRead += 1
        }
        if !stringsBlob.isEmpty {
            DomainExtractor.extract(fromBlob: stringsBlob, into: &domains)
        }
        return IPAExtractionResult(resources: resources, binaries: binariesRead, domains: domains)
    }
}
