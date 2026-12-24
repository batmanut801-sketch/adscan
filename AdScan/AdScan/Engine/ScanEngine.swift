import Foundation

struct ScanProgress: Sendable {
    let step: Int
    let totalSteps: Int
    let title: String

    var fraction: Double {
        totalSteps > 0 ? min(1.0, Double(step) / Double(totalSteps)) : 0
    }
}

struct ScanOutput: Sendable {
    let report: ScanReport
    let iconData: Data?
}

enum ScanError: LocalizedError {
    case invalidIPA(String)

    var errorDescription: String? {
        switch self {
        case .invalidIPA(let message):
            return message
        }
    }
}

/// Local static IPA scanner. It only reads files. It never changes or runs the app.
enum ScanEngine {
    private static let totalSteps = 9
    private static let stringBudgetTotal = 16 * 1024 * 1024
    private static let stringBudgetPerBinary = 6 * 1024 * 1024

    static func scan(ipaURL: URL, sourceFileName: String? = nil, onProgress: @escaping @Sendable (ScanProgress) -> Void) throws -> ScanOutput {
        let started = Date()
        let displayFileName = nonEmpty(sourceFileName) ?? ipaURL.lastPathComponent
        ScanLog.beginScan(fileName: displayFileName)
        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("AdScan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        do {
            return try scanInternal(ipaURL: ipaURL, sourceFileName: displayFileName, tempDirectory: tempDirectory, started: started, onProgress: onProgress)
        } catch {
            ScanLog.log("ERROR: \(error.localizedDescription)")
            throw error
        }
    }

    private static func scanInternal(ipaURL: URL,
                                     sourceFileName: String,
                                     tempDirectory: URL,
                                     started: Date,
                                     onProgress: @escaping @Sendable (ScanProgress) -> Void) throws -> ScanOutput {
        func report(_ step: Int, _ title: String) {
            onProgress(ScanProgress(step: step, totalSteps: totalSteps, title: title))
        }

        // Step 1: open the IPA (zip) and find Payload/*.app.
        report(1, "Opening IPA")
        ScanLog.step(1, "Opening IPA")
        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw ScanError.invalidIPA("The IPA file could not be found.")
        }
        let archive: ZipArchive
        do {
            archive = try ZipArchive(url: ipaURL)
        } catch {
            ScanLog.log("Open failed: \(error.localizedDescription)")
            throw ScanError.invalidIPA("This file is not a valid IPA. It must be a zip file made from an iPhone app. \(error.localizedDescription)")
        }
        let allEntries = archive.entries
        ScanLog.log("Zip entries: \(allEntries.count)")
        guard allEntries.count > 0 else {
            throw ScanError.invalidIPA("This file is not a valid IPA. The zip archive is empty.")
        }
        guard let appDir = firstAppDirectory(in: allEntries) else {
            throw ScanError.invalidIPA("This file is not a valid IPA. No Payload/*.app folder was found.")
        }
        let prefix = "Payload/\(appDir)/"
        let appEntries = allEntries.filter { $0.name.hasPrefix(prefix) && !$0.isDirectory }
        guard !appEntries.isEmpty else {
            throw ScanError.invalidIPA("This file is not a valid IPA. The Payload/*.app folder is empty.")
        }
        ScanLog.log("App bundle: \(prefix) (\(appEntries.count) files)")
        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        } catch {
            throw ScanError.invalidIPA("Could not create a temporary folder to read the IPA.")
        }

        // Step 2: Info.plist.
        report(2, "Reading Info.plist")
        ScanLog.step(2, "Reading Info.plist")
        guard let infoEntry = appEntries.first(where: { $0.name == prefix + "Info.plist" }) else {
            throw ScanError.invalidIPA("This file is not a valid IPA. The app has no Info.plist.")
        }
        let infoData: Data
        do {
            infoData = try archive.data(for: infoEntry, maxSize: 16 * 1024 * 1024)
        } catch {
            throw ScanError.invalidIPA("This file is not a valid IPA. Info.plist could not be read.")
        }
        guard let info = parsePlistDictionary(infoData) else {
            throw ScanError.invalidIPA("This file is not a valid IPA. Info.plist is damaged.")
        }

        let bundleName = String(appDir.dropLast(4))
        let appName = nonEmpty(info["CFBundleDisplayName"] as? String)
            ?? nonEmpty(info["CFBundleName"] as? String)
            ?? bundleName
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? "Unknown"
        let version = (info["CFBundleShortVersionString"] as? String) ?? "Unknown"
        let build = (info["CFBundleVersion"] as? String) ?? "Unknown"
        let minimumOS = (info["MinimumOSVersion"] as? String) ?? "Unknown"
        let executableName = nonEmpty(info["CFBundleExecutable"] as? String) ?? bundleName
        ScanLog.log("App: \(appName), bundle id: \(bundleID), version: \(version) (\(build)), minimum iOS: \(minimumOS), executable: \(executableName)")

        let iconData = extractIcon(archive: archive, prefix: prefix, entries: appEntries, info: info)

        // Step 3: embedded provisioning profile.
        report(3, "Reading provisioning profile")
        ScanLog.step(3, "Reading provisioning profile")
        var profileName: String?
        var teamID: String?
        var profileExpiration: String?
        var entitlements: [String] = []
        if let profileEntry = appEntries.first(where: { $0.name == prefix + "embedded.mobileprovision" }) {
            do {
                let profileData = try archive.data(for: profileEntry, maxSize: 32 * 1024 * 1024)
                if let profile = PlistHelpers.parseProvisioningProfile(profileData) {
                    profileName = profile["Name"] as? String
                    teamID = PlistHelpers.stringArray(profile["TeamIdentifier"]).first
                    if let expiration = profile["ExpirationDate"] as? Date {
                        profileExpiration = DateFormatter.adscanDay.string(from: expiration)
                    }
                    if let entitlementDict = profile["Entitlements"] as? [String: Any] {
                        entitlements = PlistHelpers.flattenPlist(entitlementDict)
                        if teamID == nil, let appID = entitlementDict["application-identifier"] as? String {
                            teamID = appID.split(separator: ".").first.map(String.init)
                        }
                    }
                    ScanLog.log("Provisioning profile: \(profileName ?? "unnamed"), team: \(teamID ?? "unknown"), entitlements: \(entitlements.count)")
                } else {
                    ScanLog.log("Provisioning profile could not be parsed.")
                }
            } catch {
                ScanLog.log("Provisioning profile read failed: \(error.localizedDescription)")
            }
        } else {
            ScanLog.log("No embedded.mobileprovision found.")
        }

        // Step 4: privacy manifests.
        report(4, "Reading privacy manifests")
        ScanLog.step(4, "Reading privacy manifests")
        var privacyManifests: [PrivacyManifestSummary] = []
        let manifestEntries = appEntries.filter { $0.name.hasSuffix("PrivacyInfo.xcprivacy") }
        for entry in manifestEntries {
            let path = relativePath(entry.name, prefix: prefix)
            do {
                let data = try archive.data(for: entry, maxSize: 8 * 1024 * 1024)
                guard let dict = parsePlistDictionary(data) else {
                    ScanLog.log("Privacy manifest is not a readable plist: \(path)")
                    continue
                }
                privacyManifests.append(PlistHelpers.parsePrivacyManifest(dict: dict, path: path))
            } catch {
                ScanLog.log("Privacy manifest read failed for \(path): \(error.localizedDescription)")
            }
        }
        privacyManifests.sort { lhs, rhs in
            if lhs.path == "PrivacyInfo.xcprivacy" { return true }
            if rhs.path == "PrivacyInfo.xcprivacy" { return false }
            return lhs.path < rhs.path
        }
        let trackingDeclared = privacyManifests.contains { $0.tracking }
        ScanLog.log("Privacy manifests found: \(privacyManifests.count); tracking declared: \(trackingDeclared)")

        // Framework folder names (evidence for SDK matching).
        var frameworkFolderSet = Set<String>()
        for entry in appEntries {
            let relative = relativePath(entry.name, prefix: prefix)
            for component in relative.split(separator: "/") where component.hasSuffix(".framework") {
                frameworkFolderSet.insert(String(component))
            }
        }
        let frameworkFolders = frameworkFolderSet.sorted()
        ScanLog.log("Framework folders: \(frameworkFolders.count)")

        // Step 5: Mach-O binaries.
        report(5, "Reading Mach-O binaries")
        ScanLog.step(5, "Reading Mach-O binaries")
        let mainEntryName = prefix + executableName
        let binaries = binaryEntries(appEntries: appEntries, prefix: prefix, executableName: executableName)
        ScanLog.log("Binaries to read: \(binaries.count)")
        report(6, "Collecting class names")
        ScanLog.step(6, "Collecting class names")

        var linkedRaw: [String] = []
        var mainArchitectures: [String] = []
        var isFat = false
        var mainEncrypted = false
        var mainBinaryValid = false
        var binaryNote: String?
        var classNames: [String] = []
        var classSeen = Set<String>()
        var stringsBlob = Data()
        var stringCount = 0

        func addClassName(_ rawName: String) {
            guard classNames.count < 8000 else { return }
            let name = decodeSwiftClassName(rawName) ?? rawName
            guard !name.isEmpty, classSeen.insert(name).inserted else { return }
            classNames.append(name)
        }

        for (index, entry) in binaries.enumerated() {
            let relative = relativePath(entry.name, prefix: prefix)
            let isMain = entry.name == mainEntryName
            let tempFile = tempDirectory.appendingPathComponent("binary-\(index)")
            do {
                try archive.extract(entry, to: tempFile)
                let data = try Data(contentsOf: tempFile, options: .mappedIfSafe)
                let mach = MachOParser.parse(data: data)
                if isMain {
                    mainBinaryValid = mach.isValid
                    mainArchitectures = mach.architectures
                    isFat = mach.isFat
                    mainEncrypted = mach.isEncrypted
                }
                ScanLog.log("Binary \(relative): valid=\(mach.isValid), archs=\(mach.architectures.joined(separator: ",")), linked=\(mach.linkedLibraries.count), encrypted=\(mach.isEncrypted), classes=\(mach.classNames.count)")
                if !mach.isValid {
                    if isMain { binaryNote = "The main binary is not a readable Mach-O file." }
                    try? FileManager.default.removeItem(at: tempFile)
                    continue
                }
                linkedRaw.append(contentsOf: mach.linkedLibraries)
                if mach.isEncrypted {
                    ScanLog.log("Binary is encrypted, skipping strings and classes: \(relative)")
                } else {
                    for name in mach.classNames {
                        addClassName(name)
                    }
                    let remaining = min(stringBudgetPerBinary, stringBudgetTotal - stringsBlob.count)
                    if remaining > 0 {
                        let extracted = StringsExtractor.extract(from: tempFile, byteBudget: remaining)
                        if !extracted.blob.isEmpty {
                            if !stringsBlob.isEmpty { stringsBlob.append(0x0A) }
                            stringsBlob.append(extracted.blob)
                            stringCount += extracted.count
                        }
                    }
                }
            } catch {
                ScanLog.log("Binary read failed for \(relative): \(error.localizedDescription)")
                if isMain { binaryNote = "The main binary could not be read." }
            }
            try? FileManager.default.removeItem(at: tempFile)
        }
        if !mainBinaryValid && binaryNote == nil {
            binaryNote = "The main binary was not found in the app bundle."
        }
        ScanLog.log("Linked libraries (raw): \(linkedRaw.count)")
        ScanLog.log("Strings extracted: \(stringCount) (\(stringsBlob.count) bytes); classes: \(classNames.count), main encrypted: \(mainEncrypted)")
        if mainEncrypted {
            ScanLog.log("Encrypted binary detected: the main binary is FairPlay-encrypted, so strings and class names inside it cannot be read. Domains come from plists, resource files and matched SDK signatures.")
        } else {
            ScanLog.log("Main binary is not encrypted; binary strings were scanned for domains.")
        }

        // Swift class names found in strings.
        var swiftAdded = 0
        for name in extractSwiftClassNames(from: stringsBlob) {
            if classNames.count >= 8000 { break }
            if classSeen.insert(name).inserted {
                classNames.append(name)
                swiftAdded += 1
            }
        }
        ScanLog.log("Swift class names added: \(swiftAdded); total classes: \(classNames.count)")

        // Step 7: domains from binary strings, plists and resource files.
        report(7, "Extracting strings and domains")
        ScanLog.step(7, "Extracting strings and domains")
        var plistText = ""
        var plistsRead = 0
        let plistEntries = appEntries.filter { $0.name.hasSuffix(".plist") || $0.name.hasSuffix(".xcprivacy") }
        for entry in plistEntries {
            guard entry.uncompressedSize <= 2 * 1024 * 1024, plistText.count < 2_000_000 else { continue }
            guard let data = try? archive.data(for: entry, maxSize: 2 * 1024 * 1024),
                  let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { continue }
            var values: [String] = []
            PlistHelpers.collectStrings(object, into: &values, limit: 2000)
            if !values.isEmpty {
                plistText += values.joined(separator: "\n") + "\n"
                plistsRead += 1
            }
        }
        // Info.plist values (URL schemes and similar hostnames).
        var infoDomainStrings: [String] = []
        PlistHelpers.collectStrings(info, into: &infoDomainStrings, limit: 2000)
        if !infoDomainStrings.isEmpty {
            let infoText = infoDomainStrings.joined(separator: "\n")
            if !plistText.contains(infoText) {
                plistText += infoText + "\n"
            }
        }
        ScanLog.log("Plists read for domains: \(plistsRead); plist text size: \(plistText.count)")

        var domainCounts: [String: Int] = [:]
        if !stringsBlob.isEmpty {
            DomainExtractor.extract(fromBlob: stringsBlob, into: &domainCounts)
        }
        ScanLog.log("Domains from binary strings: \(domainCounts.count) (binary string blob: \(stringsBlob.count) bytes, \(stringCount) strings)")
        let binaryDomainCount = domainCounts.count
        if !plistText.isEmpty {
            DomainExtractor.extract(fromText: plistText, into: &domainCounts)
        }
        let plistDomainCount = max(0, domainCounts.count - binaryDomainCount)

        // Resource files inside Payload/*.app: JSON, JS, HTML, XML, strings, text and similar.
        let resourceExtensions: Set<String> = [
            "json", "js", "mjs", "ts", "html", "htm", "xhtml", "xml", "strings", "txt",
            "css", "csv", "yaml", "yml", "svg", "geojson", "map"
        ]
        let resourceLimitPerFile = 2 * 1024 * 1024
        let resourceBudget = 32 * 1024 * 1024
        var resourceFilesRead = 0
        var resourceBytesRead = 0
        var resourceDomainsAdded = 0
        for entry in appEntries {
            if resourceBytesRead >= resourceBudget { break }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            guard resourceExtensions.contains(ext) else { continue }
            guard entry.uncompressedSize > 0, entry.uncompressedSize <= UInt64(resourceLimitPerFile) else { continue }
            guard let data = try? archive.data(for: entry, maxSize: resourceLimitPerFile) else { continue }
            let before = domainCounts.count
            if let text = String(data: data, encoding: .utf8) {
                DomainExtractor.extract(fromText: text, into: &domainCounts)
            } else {
                DomainExtractor.extractPrintableRuns(from: data, into: &domainCounts)
            }
            let added = domainCounts.count - before
            if added > 0 {
                resourceDomainsAdded += added
                let relative = relativePath(entry.name, prefix: prefix)
                ScanLog.log("Resource domains: \(added) new from \(relative)")
            }
            resourceFilesRead += 1
            resourceBytesRead += data.count
        }
        ScanLog.log("Domain scan sources: binary strings \(stringsBlob.count) bytes (\(stringCount) strings, main encrypted: \(mainEncrypted)); plists read: \(plistsRead) (+Info.plist); resource files read: \(resourceFilesRead) (\(resourceBytesRead) bytes)")
        ScanLog.log("Domains found: raw \(domainCounts.count) (binary \(binaryDomainCount), plist ~\(plistDomainCount), resource new \(resourceDomainsAdded))")
        if domainCounts.isEmpty {
            var reasons: [String] = []
            if stringsBlob.isEmpty {
                reasons.append(mainEncrypted ? "the binary is encrypted so no binary strings were readable" : "no printable strings were found in the binaries")
            }
            if plistsRead == 0 { reasons.append("no readable plist strings") }
            if resourceFilesRead == 0 { reasons.append("no readable JSON/JS/text resource files in Payload/*.app") }
            if reasons.isEmpty { reasons.append("the sources were read but no text matched the domain pattern") }
            ScanLog.log("Domain count is zero: \(reasons.joined(separator: "; "))")
        }

        // Step 8: match SDKs and tracker domains.
        report(8, "Matching SDKs and domains")
        ScanLog.step(8, "Matching SDKs and domains")
        let signatureDatabase = try SignatureDatabase.load()
        let trackerDatabase = try TrackerDatabase.load()
        let registry = TrackerRegistry(database: trackerDatabase)
        let categorySummary = SDKCategory.allCases.map { category in
            "\(category.rawValue): \(trackerDatabase.domains.filter { $0.category == category }.count)"
        }.joined(separator: ", ")
        ScanLog.log("Tracker database loaded: \(trackerDatabase.domains.count) domains; \(categorySummary)")

        var linkedPairs: [LinkedLibrary] = []
        var linkedSeen = Set<String>()
        for raw in linkedRaw where linkedSeen.insert(raw).inserted {
            linkedPairs.append(LinkedLibrary(raw: raw, display: normalizeLinked(raw)))
        }
        var displaySeen = Set<String>()
        var linkedDisplay: [String] = []
        for pair in linkedPairs where displaySeen.insert(pair.display.lowercased()).inserted {
            linkedDisplay.append(pair.display)
        }
        linkedDisplay.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        var searchBlob = stringsBlob
        var infoStrings: [String] = []
        PlistHelpers.collectStrings(info, into: &infoStrings, limit: 2000)
        let infoText = infoStrings.joined(separator: "\n")
        if !infoText.isEmpty {
            if !searchBlob.isEmpty { searchBlob.append(0x0A) }
            searchBlob.append(Data(infoText.utf8))
        }

        let sdkMatches = SDKMatcher.match(signatures: signatureDatabase.sdks,
                                         linked: linkedPairs,
                                         frameworkFolders: frameworkFolders,
                                         classNames: classNames,
                                         stringsBlob: searchBlob)

        var knownDomains: [DomainFinding] = []
        var otherDomains: [String] = []
        var seenDomainKeys = Set<String>()
        for (domain, count) in domainCounts {
            if let hit = registry.matchWithDomain(domain) {
                knownDomains.append(DomainFinding(domain: domain,
                                                  company: hit.entry.company,
                                                  category: hit.entry.category,
                                                  count: count,
                                                  matchedDomain: hit.matchedDomain,
                                                  source: "scan"))
                seenDomainKeys.insert(domain.lowercased())
                seenDomainKeys.insert(hit.matchedDomain.lowercased())
            } else if !DomainFilter.isAppleOrCDN(domain) {
                otherDomains.append(domain)
            }
        }
        let scannedTrackerDomains = knownDomains.count
        // Known tracker domains from matched SDK signatures, marked "from SDK match".
        let signatureByID = Dictionary(uniqueKeysWithValues: signatureDatabase.sdks.map { ($0.id, $0) })
        var sdkMatchedDomainCount = 0
        for match in sdkMatches {
            guard let signature = signatureByID[match.sdkID] else { continue }
            for domain in signature.domainList {
                let key = domain.lowercased()
                guard !seenDomainKeys.contains(key) else { continue }
                seenDomainKeys.insert(key)
                let hit = registry.matchWithDomain(key)
                knownDomains.append(DomainFinding(domain: key,
                                                  company: hit?.entry.company ?? signature.vendor,
                                                  category: match.category,
                                                  count: 1,
                                                  matchedDomain: hit?.matchedDomain ?? key,
                                                  source: "sdk"))
                sdkMatchedDomainCount += 1
            }
        }
        knownDomains.sort { lhs, rhs in
            if lhs.category.order != rhs.category.order { return lhs.category.order < rhs.category.order }
            if lhs.isFromSDKMatch != rhs.isFromSDKMatch { return !lhs.isFromSDKMatch }
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.domain < rhs.domain
        }
        otherDomains.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        ScanLog.log("SDK matches: \(sdkMatches.count); tracker domains: \(knownDomains.count) (\(scannedTrackerDomains) from file scan, \(sdkMatchedDomainCount) from SDK match); other domains: \(otherDomains.count); exportable tracker domains: \(knownDomains.count)")
        if scannedTrackerDomains == 0 && !domainCounts.isEmpty {
            let unmatched = domainCounts
                .filter { registry.matchWithDomain($0.key) == nil }
                .sorted { lhs, rhs in lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key }
                .prefix(15)
                .map { "\($0.key) x\($0.value)" }
            ScanLog.log("File-scan tracker match is zero. Sample unmatched raw domains (\(domainCounts.count) total): \(unmatched.joined(separator: ", "))")
            let probe = ["doubleclick.net", "google-analytics.com", "googletagmanager.com", "app-measurement.com", "googlesyndication.com"]
            let present = probe.filter { domainCounts[$0] != nil }
            let resolved = present.compactMap { name -> String? in
                guard let hit = registry.matchWithDomain(name) else { return nil }
                return "\(name)->\(hit.matchedDomain)"
            }
            ScanLog.log("Known tracker probe in raw domains: \(present.isEmpty ? "none" : present.joined(separator: ", ")); matched by registry: \(resolved.isEmpty ? "none" : resolved.joined(separator: ", ")); registry entries: \(registry.entries.count)")
        }
        if knownDomains.isEmpty && !domainCounts.isEmpty {
            ScanLog.log("Tracker domains are zero: \(domainCounts.count) raw domains were found but none matched the \(trackerDatabase.domains.count) bundled tracker domains and no matched SDK has known domains.")
        }
        if knownDomains.isEmpty && domainCounts.isEmpty {
            ScanLog.log("Tracker domains are zero: no domains were found in binary strings, plists or resources, and no matched SDK has known domains.")
        }
        for finding in knownDomains.prefix(60) {
            let matched = finding.matchedDomain ?? finding.domain
            ScanLog.log("Tracker domain: \(finding.domain) -> \(matched) [\(finding.category.rawValue), \(finding.company)] x\(finding.count)")
        }
        for match in sdkMatches {
            ScanLog.log("SDK: \(match.name) [\(match.category.rawValue)] evidence: \(match.evidence.map(\.display).joined(separator: " | "))")
        }

        // Step 9: build the report.
        report(9, "Finishing report")
        ScanLog.step(9, "Finishing report")
        let adCount = sdkMatches.filter { $0.category == .ads }.count
        let analyticsCount = sdkMatches.filter { $0.category == .analytics }.count
        var summaryParts = [
            "\(adCount) ad SDK\(adCount == 1 ? "" : "s")",
            "\(analyticsCount) analytics SDK\(analyticsCount == 1 ? "" : "s")",
            "\(knownDomains.count) tracker domain\(knownDomains.count == 1 ? "" : "s")"
        ]
        for category in [SDKCategory.attribution, .crash, .social] {
            let count = sdkMatches.filter { $0.category == category }.count
            if count > 0 {
                summaryParts.append("\(count) \(category.rawValue.lowercased()) SDK\(count == 1 ? "" : "s")".replacingOccurrences(of: "attribution sdk", with: "attribution SDK"))
            }
        }
        let summaryLine = summaryParts.joined(separator: ", ")

        let reportID = UUID()
        let iconFileName: String? = iconData != nil ? "\(reportID.uuidString).png" : nil
        let report = ScanReport(id: reportID,
                                scannedAt: Date(),
                                ipaFileName: sourceFileName,
                                appName: appName,
                                bundleID: bundleID,
                                version: version,
                                build: build,
                                minimumOS: minimumOS,
                                iconFileName: iconFileName,
                                summaryLine: summaryLine,
                                sdkMatches: sdkMatches,
                                domains: knownDomains,
                                otherDomains: otherDomains,
                                privacyManifests: privacyManifests,
                                linkedLibraries: linkedDisplay,
                                entitlements: entitlements,
                                profileName: profileName,
                                teamID: teamID,
                                profileExpiration: profileExpiration,
                                binaryEncrypted: mainEncrypted,
                                binaryNote: binaryNote,
                                architectures: mainArchitectures,
                                isFatBinary: isFat,
                                classCount: classNames.count,
                                stringCount: stringCount)

        let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
        ScanLog.log("Done in \(elapsed)s. App: \(appName). \(summaryLine). Encrypted: \(mainEncrypted). Note: \(binaryNote ?? "none")")
        return ScanOutput(report: report, iconData: iconData)
    }

    // MARK: - Helpers

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func parsePlistDictionary(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    private static func relativePath(_ name: String, prefix: String) -> String {
        name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }

    private static func firstAppDirectory(in entries: [ZipEntry]) -> String? {
        var candidates = Set<String>()
        for entry in entries {
            let components = entry.name.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count >= 3, components[0] == "Payload" else { continue }
            let app = String(components[1])
            if app.hasSuffix(".app"), !app.hasPrefix(".") {
                candidates.insert(app)
            }
        }
        for app in candidates.sorted() where entries.contains(where: { $0.name == "Payload/\(app)/Info.plist" }) {
            return app
        }
        return candidates.sorted().first
    }

    private static func binaryEntries(appEntries: [ZipEntry], prefix: String, executableName: String) -> [ZipEntry] {
        var result: [ZipEntry] = []
        var seen = Set<String>()
        func add(_ entry: ZipEntry) {
            if seen.insert(entry.name).inserted { result.append(entry) }
        }
        if let mainEntry = appEntries.first(where: { $0.name == prefix + executableName }) {
            add(mainEntry)
        }
        for entry in appEntries {
            let relative = relativePath(entry.name, prefix: prefix)
            let components = relative.split(separator: "/").map(String.init)
            guard components.count >= 3 else { continue }
            let last = components[components.count - 1]
            let parent = components[components.count - 2]
            if parent.hasSuffix(".framework"), last == String(parent.dropLast(10)) {
                add(entry)
            } else if components[0] == "Frameworks", last.hasSuffix(".dylib") {
                add(entry)
            } else if parent.hasSuffix(".appex") || parent.hasSuffix(".app") {
                let suffixLength = parent.hasSuffix(".appex") ? 6 : 4
                if last == String(parent.dropLast(suffixLength)) { add(entry) }
            } else if last.hasSuffix(".dylib"), components.contains("Frameworks") {
                add(entry)
            }
        }
        return result
    }

    private static func normalizeLinked(_ raw: String) -> String {
        let components = raw.split(separator: "/").map(String.init)
        if let framework = components.first(where: { $0.hasSuffix(".framework") }) { return framework }
        if let last = components.last, !last.isEmpty { return last }
        return raw
    }

    private static func extractIcon(archive: ZipArchive, prefix: String, entries: [ZipEntry], info: [String: Any]) -> Data? {
        var iconNames: [String] = []
        if let icons = info["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] {
            iconNames.append(contentsOf: PlistHelpers.stringArray(primary["CFBundleIconFiles"]))
            if let name = primary["CFBundleIconName"] as? String { iconNames.append(name) }
        }
        let topLevel = entries.filter { entry in
            let relative = relativePath(entry.name, prefix: prefix)
            return !relative.contains("/") && relative.lowercased().hasSuffix(".png") && !relative.hasPrefix("_")
        }
        var candidates: [ZipEntry] = []
        for entry in topLevel {
            let relative = relativePath(entry.name, prefix: prefix)
            let base = (relative as NSString).deletingPathExtension
            let matches = iconNames.contains { name in
                base == name || base.hasPrefix(name) || relative == name
            } || base.lowercased().contains("appicon") || base.lowercased().contains("icon")
            if matches { candidates.append(entry) }
        }
        func score(_ entry: ZipEntry) -> Int {
            let relative = relativePath(entry.name, prefix: prefix).lowercased()
            var value = 0
            if relative.contains("appicon") { value += 100 }
            if relative.contains("60x60") { value += 40 }
            if relative.contains("@3x") { value += 30 } else if relative.contains("@2x") { value += 20 }
            if relative.contains("1024") { value += 10 }
            if relative.contains("ipad") { value -= 5 }
            return value
        }
        for entry in candidates.sorted(by: { score($0) > score($1) }).prefix(5) {
            if let data = try? archive.data(for: entry, maxSize: 8 * 1024 * 1024), data.count > 100 {
                return data
            }
        }
        return nil
    }

    private static func decodeSwiftClassName(_ rawName: String) -> String? {
        guard rawName.hasPrefix("_TtC") else { return nil }
        let chars = Array(rawName.dropFirst(4))
        var index = 0
        func readIdentifier() -> String? {
            var lengthText = ""
            while index < chars.count, chars[index].isNumber {
                lengthText.append(chars[index])
                index += 1
            }
            guard let length = Int(lengthText), length > 0, index + length <= chars.count else { return nil }
            let identifier = String(chars[index..<(index + length)])
            index += length
            return identifier
        }
        guard let module = readIdentifier(), let type = readIdentifier() else { return nil }
        return "\(module).\(type)"
    }

    private static func extractSwiftClassNames(from blob: Data) -> [String] {
        guard !blob.isEmpty else { return [] }
        let text = String(decoding: blob, as: UTF8.self)
        let ns = text as NSString
        guard let regex = try? NSRegularExpression(pattern: "_TtC[0-9]{1,4}[A-Za-z_][A-Za-z0-9_]*", options: []) else { return [] }
        var names: [String] = []
        var seen = Set<String>()
        regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) { match, _, stop in
            guard let match else { return }
            let token = ns.substring(with: match.range)
            if let name = decodeSwiftClassName(token), seen.insert(name).inserted {
                names.append(name)
            }
            if names.count >= 500 { stop.pointee = true }
        }
        return names
    }
}
