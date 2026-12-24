import SwiftUI

struct ContentView: View {
    @StateObject private var store = ScanStore()

    var body: some View {
        ImportView()
            .environmentObject(store)
    }
}
