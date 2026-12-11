import SwiftUI

@main
struct TheCastlesGamingHubApp: App {
    @StateObject private var model = HubModel()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Proyectos") {
                Button("Refrescar desde GitHub") {
                    Task { await model.refresh() }
                }.keyboardShortcut("r", modifiers: [.command])
            }
        }
    }
}
