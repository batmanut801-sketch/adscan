import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @EnvironmentObject private var store: ScanStore
    @State private var showImporter = false
    @State private var path: [ScanReport] = []
    @State private var pendingDelete: ScanReport?
    @State private var showDeleteConfirm = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                heroCard
                    .adscanRow()

                importCard
                    .adscanRow()
                if store.isScanning {
                    scanningCard
                        .adscanRow()
                }
                if let error = store.errorMessage {
                    errorCard(error)
                        .adscanRow()
                }

                SectionTitle(title: "Recent scans", subtitle: store.recentReports.isEmpty ? nil : "Tap a scan to open it. Swipe left to delete.")
                    .adscanRow()

                if store.recentReports.isEmpty {
                    Card {
                        EmptyStateView(title: "No scans yet",
                                       message: "Pick an IPA to start a scan.",
                                       systemImage: "clock.arrow.circlepath")
                    }
                    .adscanRow()
                } else {
                    ForEach(store.recentReports) { report in
                        NavigationLink(value: report) {
                            RecentScanRow(report: report)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = report
                                showDeleteConfirm = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .adscanRow()
                    }
                }

                footerNote
                    .adscanRow()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("AdScan")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: ScanReport.self) { report in
                ReportView(report: report)
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        store.startScan(from: url)
                    }
                case .failure(let error):
                    let message = "Could not open the file picker. \(error.localizedDescription)"
                    ScanLog.log(message)
                    store.errorMessage = message
                }
            }
            .onOpenURL { url in
                store.startScan(from: url)
            }
            .onChange(of: store.completedReport) { _, report in
                if let report {
                    path = [report]
                    store.completedReport = nil
                }
            }
            .confirmationDialog("Delete scan?",
                                isPresented: $showDeleteConfirm,
                                titleVisibility: .visible,
                                presenting: pendingDelete) { report in
                Button("Delete scan and IPA copy", role: .destructive) {
                    store.deleteScan(report)
                }
                Button("Cancel", role: .cancel) {}
            } message: { report in
                Text("This removes the scan record and the stored IPA copy for \(report.appName) from AdScan. This cannot be undone.")
            }
        }
    }

    private var heroCard: some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    LinearGradient(colors: [Color.indigo, Color.blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text("AdScan")
                        .font(.title2.bold())
                    Text("Find ad and analytics SDKs in an IPA. Everything runs on this iPhone. No network.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var importCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    store.clearError()
                    showImporter = true
                } label: {
                    Label("Choose IPA", systemImage: "doc.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.isScanning)

                Text("Pick an .ipa from Files. You can also share an .ipa to AdScan from another app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scanningCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.indigo)
                    Text(store.progressTitle)
                        .font(.headline)
                }
                ProgressView(value: min(max(store.progressFraction, 0), 1))
                    .tint(.indigo)
                Text("AdScan only reads files. It never changes or runs the app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Dismiss") {
                        store.clearError()
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private var footerNote: some View {
        Text("Files app: On My iPhone > AdScan holds adscan-log.txt and exported domain lists.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }
}

private extension View {
    func adscanRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct RecentScanRow: View {
    let report: ScanReport

    var body: some View {
        Card {
            HStack(spacing: 12) {
                AppIconView(report: report, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(report.appName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(report.summaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(report.scannedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
