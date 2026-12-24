import Foundation

enum PlistHelpers {
    static func boolValue(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    static func stringArray(_ value: Any?) -> [String] {
        (value as? [Any])?.compactMap { $0 as? String } ?? []
    }

    /// Turns an entitlements dictionary into readable "key: value" lines.
    static func flattenPlist(_ value: Any) -> [String] {
        var lines: [String] = []
        flatten(value, key: "", into: &lines)
        return lines
    }

    private static func flatten(_ value: Any, key: String, into lines: inout [String]) {
        if let dict = value as? [String: Any] {
            for childKey in dict.keys.sorted() {
                let nextKey = key.isEmpty ? childKey : "\(key).\(childKey)"
                flatten(dict[childKey] as Any, key: nextKey, into: &lines)
            }
        } else if let array = value as? [Any] {
            if array.isEmpty {
                lines.append("\(key): (empty)")
            } else {
                for item in array {
                    flatten(item, key: key, into: &lines)
                }
            }
        } else if let string = value as? String {
            lines.append("\(key): \(string)")
        } else if let number = value as? NSNumber {
            let objCType = String(cString: number.objCType)
            if objCType == "c" || objCType == "B" {
                lines.append("\(key): \(number.boolValue ? "true" : "false")")
            } else {
                lines.append("\(key): \(number.stringValue)")
            }
        } else if let date = value as? Date {
            lines.append("\(key): \(DateFormatter.adscanDay.string(from: date))")
        } else if value is Data {
            lines.append("\(key): (data)")
        } else {
            lines.append("\(key): \(value)")
        }
    }

    static func parseProvisioningProfile(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: [], in: start.lowerBound..<data.endIndex) else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        return (try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil)) as? [String: Any]
    }

    static func parsePrivacyManifest(dict: [String: Any], path: String) -> PrivacyManifestSummary {
        let tracking = boolValue(dict["NSPrivacyTracking"]) ?? false
        let trackingDomains = stringArray(dict["NSPrivacyTrackingDomains"])

        var collected: [CollectedDataType] = []
        if let items = dict["NSPrivacyCollectedDataTypes"] as? [Any] {
            for item in items {
                guard let entry = item as? [String: Any],
                      let rawName = entry["NSPrivacyCollectedDataType"] as? String else { continue }
                let purposes = stringArray(entry["NSPrivacyCollectedDataTypePurposes"]).map { PrettyLabels.collectedPurpose($0) }
                collected.append(CollectedDataType(name: PrettyLabels.dataType(rawName),
                                                   linked: boolValue(entry["NSPrivacyCollectedDataTypeLinked"]),
                                                   tracking: boolValue(entry["NSPrivacyCollectedDataTypeTracking"]),
                                                   purposes: purposes))
            }
        }

        var apis: [AccessedAPI] = []
        if let items = dict["NSPrivacyAccessedAPITypes"] as? [Any] {
            for item in items {
                guard let entry = item as? [String: Any],
                      let rawName = entry["NSPrivacyAccessedAPIType"] as? String else { continue }
                let reasons = stringArray(entry["NSPrivacyAccessedAPITypeReasons"])
                apis.append(AccessedAPI(name: PrettyLabels.accessedAPI(rawName), reasons: reasons))
            }
        }

        return PrivacyManifestSummary(path: path,
                                      tracking: tracking,
                                      trackingDomains: trackingDomains.sorted(),
                                      collectedData: collected,
                                      accessedAPIs: apis)
    }

    static func collectStrings(_ value: Any, into strings: inout [String], limit: Int) {
        guard strings.count < limit else { return }
        if let string = value as? String {
            if !string.isEmpty, string.count <= 4096 { strings.append(string) }
        } else if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                if !key.isEmpty, key.count <= 512, strings.count < limit { strings.append(key) }
                collectStrings(dict[key] as Any, into: &strings, limit: limit)
            }
        } else if let array = value as? [Any] {
            for item in array {
                if strings.count >= limit { break }
                collectStrings(item, into: &strings, limit: limit)
            }
        }
    }
}

extension DateFormatter {
    static let adscanDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
