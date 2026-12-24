import SwiftUI
import UIKit

struct ReportView: View {
    let report: ScanReport

    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss
    @State private var exportMessage = ""
    @State private var showExportAlert = false
    @State private var showDeleteConfirm = false
    @State private var copiedKey: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                if report.binaryEncrypted || report.binaryNote != nil {
                    binaryWarningCard
                }
                sdkSection
                domainsSection
                privacySection
                profileSection
                linkedLibrariesSection
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(report.appName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete scan")
            }
        }
        .safeAreaInset(edge: .bottom) {
            exportBar
        }
        .alert("Export domains", isPresented: $showExportAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportMessage)
        }
        .confirmationDialog("Delete this scan?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete scan and IPA copy", role: .destructive) {
                store.deleteScan(report)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the scan record and the stored IPA copy from AdScan. This cannot be undone.")
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    AppIconView(report: report, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(report.appName)
                            .font(.title2.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(report.bundleID)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Text("Version \(report.version) (\(report.build))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text("Minimum iOS \(report.minimumOS)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(report.summaryLine)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    StatCard(title: "Ad SDKs", value: "\(report.adCount)", systemImage: "megaphone.fill", tint: .red)
                    StatCard(title: "Analytics SDKs", value: "\(report.analyticsCount)", systemImage: "chart.bar.fill", tint: .orange)
                    StatCard(title: "Tracker domains", value: "\(report.trackerDomainCount)", systemImage: "globe", tint: .indigo)
                }
                Text("Scanned \(report.scannedAt.formatted(date: .abbreviated, time: .shortened)) from \(report.ipaFileName)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var binaryWarningCard: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .foregroundStyle(.orange)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text(report.binaryEncrypted ? "Encrypted binary" : "Binary note")
                        .font(.headline)
                    if report.binaryEncrypted {
                        Text("This app binary is encrypted for the App Store (FairPlay). AdScan cannot read encrypted App Store binaries. It still shows Info.plist, provisioning profile, privacy manifest and resource info. SDK and domain results may be incomplete.")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = report.binaryNote {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - SDKs

    private var sdkSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "SDKs", subtitle: "Matched against the built-in signature list.")
            if report.sdkMatches.isEmpty {
                Card {
                    EmptyStateView(title: "No known SDKs found",
                                   message: report.binaryEncrypted ? "The encrypted binary limits this scan. Plist and resource info are still shown below." : "No SDK signatures matched this app.",
                                   systemImage: "shippingbox")
                }
            } else {
                ForEach(SDKCategory.allCases, id: \.self) { category in
                    let matches = report.sdks(in: category)
                    if !matches.isEmpty {
                        HStack(spacing: 8) {
                            CategoryBadge(category: category)
                            Text("\(category.title) SDKs")
                                .font(.subheadline.weight(.semibold))
                            Text("\(matches.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                        ForEach(matches) { match in
                            sdkCard(match)
                        }
                    }
                }
            }
        }
    }

    private func sdkCard(_ match: SDKMatch) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(match.name)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(match.vendor)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    CategoryBadge(category: match.category)
                }
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(match.evidence.prefix(6))) { item in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: evidenceIcon(item.kind))
                                .font(.caption2)
                                .foregroundStyle(match.category.color)
                                .frame(width: 14)
                            Text(item.display)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if match.evidence.count > 6 {
                        Text("+\(match.evidence.count - 6) more matches")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func evidenceIcon(_ kind: String) -> String {
        switch kind {
        case "linked": return "link"
        case "framework": return "shippingbox"
        case "class": return "cube"
        case "string": return "text.quote"
        default: return "checkmark"
        }
    }

    // MARK: - Domains

    private var domainsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom) {
                SectionTitle(title: "Tracker domains", subtitle: "Known trackers found in files and matched SDKs.")
                if !report.domains.isEmpty {
                    Button {
                        copy(report.exportableDomains.joined(separator: "\n"), key: "all-domains")
                    } label: {
                        Label(copiedKey == "all-domains" ? "Copied" : "Copy all", systemImage: copiedKey == "all-domains" ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                }
            }

            if report.domains.isEmpty {
                Card {
                    EmptyStateView(title: "No known tracker domains found",
                                   message: report.binaryEncrypted ? "App binary is encrypted, so links inside the app cannot be read. Domains come from the SDK list." : "No domains were found in binary strings, plists or resource files, and no SDK matched.",
                                   systemImage: "globe")
                }
            }

            ForEach(SDKCategory.allCases, id: \.self) { category in
                let findings = report.domains(in: category)
                if !findings.isEmpty {
                    domainGroup(category: category, findings: findings)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Other third-party domains")
                        .font(.subheadline.weight(.semibold))
                    Text("Not in the known tracker list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !report.otherDomains.isEmpty {
                    Button {
                        copy(report.otherDomains.joined(separator: "\n"), key: "other")
                    } label: {
                        Label(copiedKey == "other" ? "Copied" : "Copy list", systemImage: copiedKey == "other" ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                }
            }
            .padding(.top, 6)

            if report.otherDomains.isEmpty {
                Card {
                    Text("No other third-party domains found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(report.otherDomains, id: \.self) { domain in
                            HStack(spacing: 8) {
                                Text(domain)
                                    .font(.footnote)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                CopyButton(copied: copiedKey == domain) {
                                    copy(domain, key: domain)
                                }
                            }
                            .padding(.vertical, 7)
                            if domain != report.otherDomains.last {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func domainGroup(category: SDKCategory, findings: [DomainFinding]) -> some View {
        let key = "category-\(category.rawValue)"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CategoryBadge(category: category)
                Text("\(category.title) \(findings.count)")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Button {
                    copy(findings.map(\.domain).joined(separator: "\n"), key: key)
                } label: {
                    Label(copiedKey == key ? "Copied" : "Copy list", systemImage: copiedKey == key ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(category.color)
            }
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(findings) { finding in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(finding.domain)
                                    .font(.footnote.weight(.medium))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(domainSubtitle(finding))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            CopyButton(copied: copiedKey == finding.domain) {
                                copy(finding.domain, key: finding.domain)
                            }
                        }
                        .padding(.vertical, 7)
                        if finding.id != findings.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func domainSubtitle(_ finding: DomainFinding) -> String {
        if finding.isFromSDKMatch {
            return "\(finding.company) - from SDK match"
        }
        var text = "\(finding.company) - found \(finding.count)x"
        if let matched = finding.matchedDomain, matched != finding.domain {
            text += " - matched \(matched)"
        }
        return text
    }

    private func copy(_ text: String, key: String) {
        UIPasteboard.general.string = text
        copiedKey = key
        let feedback = UIImpactFeedbackGenerator(style: .light)
        feedback.impactOccurred()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if copiedKey == key { copiedKey = nil }
        }
    }

    // MARK: - Privacy manifest

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Privacy manifest", subtitle: "Apple privacy details found inside the app bundle.")
            if report.privacyManifests.isEmpty {
                Card {
                    EmptyStateView(title: "No privacy manifest found",
                                   message: "No PrivacyInfo.xcprivacy file was found in this app bundle.",
                                   systemImage: "hand.raised")
                }
            } else {
                ForEach(report.privacyManifests) { manifest in
                    manifestCard(manifest)
                }
            }
        }
    }

    private func manifestCard(_ manifest: PrivacyManifestSummary) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.indigo)
                    Text(manifest.path)
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Image(systemName: manifest.tracking ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(manifest.tracking ? Color.orange : Color.green)
                    Text("Tracking declared: \(manifest.tracking ? "Yes" : "No")")
                        .font(.subheadline.weight(.semibold))
                }
                if !manifest.trackingDomains.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tracking domains")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(manifest.trackingDomains, id: \.self) { domain in
                            Text(domain)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Collected data types (\(manifest.collectedData.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if manifest.collectedData.isEmpty {
                        Text("None listed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(manifest.collectedData) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name)
                                    .font(.footnote.weight(.medium))
                                HStack(spacing: 6) {
                                    if item.linked == true { tag("Linked", color: .blue) }
                                    if item.tracking == true { tag("Tracking", color: .orange) }
                                    if item.linked == false && item.tracking != true { tag("Not linked", color: .secondary) }
                                }
                                if !item.purposes.isEmpty {
                                    Text("Purposes: \(item.purposes.joined(separator: ", "))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Required-reason APIs (\(manifest.accessedAPIs.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if manifest.accessedAPIs.isEmpty {
                        Text("None listed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(manifest.accessedAPIs) { api in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(api.name)
                                    .font(.footnote.weight(.medium))
                                if !api.reasons.isEmpty {
                                    Text("Reasons: \(api.reasons.joined(separator: ", "))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - Provisioning profile

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Provisioning profile", subtitle: "Embedded profile and its entitlements.")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    if report.profileName != nil || report.teamID != nil || report.profileExpiration != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            if let name = report.profileName {
                                profileRow("Name", name)
                            }
                            if let team = report.teamID {
                                profileRow("Team ID", team)
                            }
                            if let expires = report.profileExpiration {
                                profileRow("Expires", expires)
                            }
                        }
                    } else {
                        Text("No embedded.mobileprovision was found or it could not be read.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Entitlements (\(report.entitlements.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if report.entitlements.isEmpty {
                            Text("No entitlements listed.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(report.entitlements, id: \.self) { line in
                                Text(line)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func profileRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.footnote.weight(.medium))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Linked libraries

    private var linkedLibrariesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Linked libraries", subtitle: "Libraries and frameworks linked by app binaries.")
            Card {
                if report.linkedLibraries.isEmpty {
                    Text(report.binaryEncrypted ? "The encrypted binary limited this scan." : "No linked libraries found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(report.linkedLibraries, id: \.self) { library in
                            Text(library)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 4)
                            if library != report.linkedLibraries.last {
                                Divider()
                            }
                        }
                    }
                }
            }
            if !report.architectures.isEmpty {
                Text("Architectures: \(report.architectures.joined(separator: ", "))\(report.isFatBinary ? " (fat binary)" : "") - \(report.classCount) classes, \(report.stringCount) strings read")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Export

    private var exportBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                exportDomains()
            } label: {
                Label(copiedKey == "export" ? "Exported" : "Export domains (.txt)", systemImage: "square.and.arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.indigo)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
    }

    private func exportDomains() {
        guard !report.exportableDomains.isEmpty else {
            exportMessage = "No tracker domains were found, so there is nothing to export."
            showExportAlert = true
            return
        }
        do {
            let url = try DomainExporter.export(report: report)
            exportMessage = "Saved \(url.lastPathComponent) to On My iPhone > AdScan. Open Files to import it into AdGuard DNS. It has \(report.exportableDomains.count) tracker domains (ads, analytics and others), one per line. Other third-party domains are not included."
        } catch {
            ScanLog.log("Export failed: \(error.localizedDescription)")
            exportMessage = "Could not save the file. \(error.localizedDescription)"
        }
        showExportAlert = true
    }
}
