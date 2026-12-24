import Foundation
import SwiftUI

final class ScanStore: ObservableObject {
    @Published var recentReports: [ScanReport] = []
    @Published var isScanning = false
    @Published var progressTitle = ""
    @Published var progressFraction: Double = 0
    @Published var errorMessage: String?
    @Published var completedReport: ScanReport?

    private let maxRecent = 20

    init() {
        AppPaths.setup()
        loadReports()
    }

    func startScan(from url: URL) {
        guard !isScanning else { return }
        errorMessage = nil
        completedReport = nil

        let fileName = url.lastPathComponent
        guard url.pathExtension.lowercased() == "ipa" else {
            errorMessage = "This file is not an .ipa file. Pick an IPA exported from an iPhone app."
            ScanLog.log("Import rejected: not an .ipa file (\(fileName))")
            return
        }

        AppPaths.setup()
        isScanning = true
        progressTitle = "Preparing file..."
        progressFraction = 0
        ScanLog.log("Import started: \(fileName)")

        let accessed = url.startAccessingSecurityScopedResource()
        let inboxURL = AppPaths.inboxDirectory.appendingPathComponent("\(UUID().uuidString).ipa")

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: inboxURL.path) { try? fm.removeItem(at: inboxURL) }
                try fm.copyItem(at: url, to: inboxURL)
            } catch {
                if accessed { url.stopAccessingSecurityScopedResource() }
                ScanLog.log("Import failed: could not copy the file: \(error.localizedDescription)")
                await MainActor.run {
                    self?.isScanning = false
                    self?.errorMessage = "Could not read the file. \(error.localizedDescription)"
                }
                return
            }
            if accessed { url.stopAccessingSecurityScopedResource() }

            do {
                let output = try ScanEngine.scan(ipaURL: inboxURL, sourceFileName: fileName) { progress in
                    Task { @MainActor [weak self] in
                        self?.progressTitle = progress.title
                        self?.progressFraction = progress.fraction
                    }
                }
                // Keep the imported IPA copy inside the app's folder so the user can delete it later.
                let storedURL = AppPaths.storedIPAURL(for: output.report.id)
                do {
                    try FileManager.default.createDirectory(at: AppPaths.ipaDirectory, withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: storedURL.path) {
                        try FileManager.default.removeItem(at: storedURL)
                    }
                    try FileManager.default.moveItem(at: inboxURL, to: storedURL)
                    ScanLog.log("Stored IPA copy: \(storedURL.lastPathComponent)")
                } catch {
                    try? FileManager.default.removeItem(at: inboxURL)
                    ScanLog.log("Could not store the IPA copy: \(error.localizedDescription)")
                }
                await MainActor.run {
                    self?.finishScan(output)
                }
            } catch {
                try? FileManager.default.removeItem(at: inboxURL)
                ScanLog.log("Scan failed: \(error.localizedDescription)")
                await MainActor.run {
                    self?.isScanning = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func finishScan(_ output: ScanOutput) {
        let report = output.report
        if let iconData = output.iconData, let iconName = report.iconFileName {
            try? iconData.write(to: AppPaths.iconsDirectory.appendingPathComponent(iconName), options: .atomic)
        }
        saveReport(report)
        isScanning = false
        progressFraction = 1
        recentReports.removeAll { $0.id == report.id }
        recentReports.insert(report, at: 0)
        if recentReports.count > maxRecent {
            for old in recentReports.dropFirst(maxRecent) {
                deleteReportFiles(old)
            }
            recentReports = Array(recentReports.prefix(maxRecent))
        }
        completedReport = report
        ScanLog.log("Scan finished: \(report.appName): \(report.summaryLine)")
    }

    private func saveReport(_ report: ScanReport) {
        do {
            let data = try JSONEncoder.adscan.encode(report)
            let url = AppPaths.reportsDirectory.appendingPathComponent("\(report.id.uuidString).json")
            try data.write(to: url, options: .atomic)
        } catch {
            ScanLog.log("Could not save report: \(error.localizedDescription)")
        }
    }

    private func loadReports() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: AppPaths.reportsDirectory, includingPropertiesForKeys: nil) else { return }
        var loaded: [ScanReport] = []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let report = try? JSONDecoder.adscan.decode(ScanReport.self, from: data) {
                loaded.append(report)
            }
        }
        recentReports = Array(loaded.sorted { $0.scannedAt > $1.scannedAt }.prefix(maxRecent))
    }

    private func deleteReportFiles(_ report: ScanReport) {
        let fm = FileManager.default
        try? fm.removeItem(at: AppPaths.reportsDirectory.appendingPathComponent("\(report.id.uuidString).json"))
        if let iconName = report.iconFileName {
            let iconURL = AppPaths.iconsDirectory.appendingPathComponent((iconName as NSString).lastPathComponent)
            try? fm.removeItem(at: iconURL)
        }
        // Only touches the app's own stored copy of this IPA.
        try? fm.removeItem(at: AppPaths.storedIPAURL(for: report.id))
    }

    /// Deletes a scan record, its icon and its stored IPA copy from the app's own folder.
    func deleteScan(_ report: ScanReport) {
        recentReports.removeAll { $0.id == report.id }
        if completedReport?.id == report.id { completedReport = nil }
        deleteReportFiles(report)
        ScanLog.log("Deleted scan: \(report.appName) (record, icon and stored IPA copy)")
    }

    func clearError() {
        errorMessage = nil
    }
}
