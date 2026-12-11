import Foundation
import AppKit

@MainActor
final class HubModel: ObservableObject {
    @Published var settings: HubSettings = .load()
    @Published var runtimes: [MacProtRuntime] = []
    @Published var huds: [HudInstall] = []
    @Published var selectedGameID: String = ""
    @Published var status: String = ""
    @Published var log: String = ""

    init() {
        refresh()
        selectedGameID = settings.lastSelectedGameID
    }

    var selectedGame: GameProfile? {
        get { settings.games.first { $0.id == selectedGameID } }
        set {
            guard let newValue else { return }
            if let idx = settings.games.firstIndex(where: { $0.id == newValue.id }) {
                settings.games[idx] = newValue
                persist()
            }
        }
    }

    func refresh() {
        runtimes = Detector.macProtRuntimes()
        huds = Detector.theCastleHUDInstalls()
        if settings.defaultRuntimePath.isEmpty {
            settings.defaultRuntimePath = runtimes.first?.path ?? ""
        }
        if settings.theCastleHUDPath.isEmpty {
            settings.theCastleHUDPath = huds.first?.path ?? ""
        }
        if selectedGameID.isEmpty { selectedGameID = settings.games.first?.id ?? "" }
        status = "Runtimes MacProt: \(runtimes.count) · HUDs: \(huds.count) · Juegos: \(settings.games.count)"
    }

    func persist() {
        settings.lastSelectedGameID = selectedGameID
        do { try settings.save() } catch { status = "Error guardando config: \(error.localizedDescription)" }
    }

    func addGame() {
        var g = GameProfile(name: "Nuevo juego", executable: "", prefixPath: HubSettings.supportDir + "/Prefixes/NuevoJuego")
        g.runtimePath = settings.defaultRuntimePath
        settings.games.append(g)
        selectedGameID = g.id
        persist()
    }

    func deleteSelected() {
        settings.games.removeAll { $0.id == selectedGameID }
        selectedGameID = settings.games.first?.id ?? ""
        persist()
    }

    func updateSelected(_ mutate: (inout GameProfile) -> Void) {
        guard let idx = settings.games.firstIndex(where: { $0.id == selectedGameID }) else { return }
        mutate(&settings.games[idx])
        persist()
    }

    func launchSelected() {
        guard let game = selectedGame else { status = "No hay juego seleccionado."; return }
        do {
            let result = try Launcher.launch(game: game, settings: settings)
            let cmd = result.command.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
            log = "PID \(result.pid ?? -1)\n\(cmd)\n\nENV:\n" + result.environment.keys.sorted().map { "\($0)=\(result.environment[$0] ?? "")" }.joined(separator: "\n")
            status = "Lanzado \(game.name) (PID \(result.pid ?? -1)). Log: \(HubSettings.supportDir)/last-launch.log"
        } catch {
            status = "Error al lanzar: \(error.localizedDescription)"
        }
    }

    func revealConfig() {
        NSWorkspace.shared.selectFile(HubSettings.configPath, inFileViewerRootedAtPath: HubSettings.supportDir)
    }
}
