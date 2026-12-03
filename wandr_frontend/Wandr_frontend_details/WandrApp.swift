import SwiftUI

@main
struct WandrApp: App {
    @StateObject private var store = AppStore()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(store).tint(WandrStyle.green).preferredColorScheme(.light)
                .task { await store.start() }
        }
    }
}
