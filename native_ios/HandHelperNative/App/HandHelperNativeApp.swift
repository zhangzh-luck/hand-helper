import SwiftUI

@main
struct HandHelperNativeApp: App {
#if !SCROLL_EDGE_PROTOTYPE
    @StateObject private var state = AppState()
#endif

    var body: some Scene {
        WindowGroup {
#if SCROLL_EDGE_PROTOTYPE
            ScrollEdgePrototypeHost()
#else
            RootView()
                .environmentObject(state)
                .preferredColorScheme(state.appearance.colorScheme)
                .task { await state.restoreSession() }
#endif
        }
    }
}
