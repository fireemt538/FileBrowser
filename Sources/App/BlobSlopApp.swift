import SwiftUI

@main
struct BlobSlopApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .onAppear { state.bootstrap() }
        }
    }
}
