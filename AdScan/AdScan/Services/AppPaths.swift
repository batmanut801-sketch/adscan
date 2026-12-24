import Foundation

enum AppPaths {
    static var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AdScan", isDirectory: true)
    }

    static var reportsDirectory: URL {
        appSupportDirectory.appendingPathComponent("reports", isDirectory: true)
    }

    static var iconsDirectory: URL {
        appSupportDirectory.appendingPathComponent("icons", isDirectory: true)
    }

    static var inboxDirectory: URL {
        appSupportDirectory.appendingPathComponent("inbox", isDirectory: true)
    }

    static func setup() {
        let fm = FileManager.default
        for directory in [appSupportDirectory, reportsDirectory, iconsDirectory, inboxDirectory] {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: ScanLog.fileURL.path) {
            fm.createFile(atPath: ScanLog.fileURL.path, contents: Data())
        }
    }

    static func iconURL(for report: ScanReport) -> URL? {
        guard let name = report.iconFileName else { return nil }
        let url = iconsDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

enum DomainExporter {
    /// Writes known tracker domains to Documents/adscan-domains-<appname>.txt.
    static func export(report: ScanReport) throws -> URL {
        let domains = report.exportableDomains
        let fileName = "adscan-domains-\(sanitize(report.appName)).txt"
        let url = AppPaths.documentsDirectory.appendingPathComponent(fileName)
        let text = domains.isEmpty ? "" : domains.joined(separator: "\n") + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        ScanLog.log("Exported \(domains.count) tracker domains to \(fileName)")
        return url
    }

    static func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var output = ""
        for scalar in name.unicodeScalars {
            if allowed.contains(scalar) {
                output.unicodeScalars.append(scalar)
            } else if scalar == " " {
                output.append("-")
            }
        }
        let trimmed = output.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return trimmed.isEmpty ? "app" : trimmed
    }
}
