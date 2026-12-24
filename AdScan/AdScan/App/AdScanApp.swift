import SwiftUI

@main
struct AdScanApp: App {
    init() {
        AppPaths.setup()
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        ScanLog.log("App launch, build \(build)")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(.indigo)
        }
    }
}
