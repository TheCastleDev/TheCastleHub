import SwiftUI

@main
struct TheCastlesGamingHubApp: App {
    @StateObject private var model = HubModel()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 640)
        }
        .windowStyle(.titleBar)
    }
}
