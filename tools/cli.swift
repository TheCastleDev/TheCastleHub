import Foundation

func usage() {
    print("""
    thecastlegub - TheCastle's GamingHub CLI

    Uso:
      thecastlegub status
      thecastlegub runtimes
      thecastlegub huds
      thecastlegub games
      thecastlegub launch <game-id|name>
    """)
}

func load() -> HubSettings { HubSettings.load() }

@main
struct CastleHubCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else { usage(); return }

        switch cmd {
        case "status":
            let s = load()
            let runtimes = Detector.macProtRuntimes()
            let huds = Detector.theCastleHUDInstalls()
            print("config: \(HubSettings.configPath)")
            print("runtimes: \(runtimes.count)")
            print("huds: \(huds.count)")
            print("games: \(s.games.count)")
            print("defaultRuntime: \(s.defaultRuntimePath)")
            print("hud: \(s.theCastleHUDPath)")
        case "runtimes":
            for r in Detector.macProtRuntimes() { print("\(r.name)\t\(r.path)") }
        case "huds":
            for h in Detector.theCastleHUDInstalls() { print("\(h.name)\t\(h.path)") }
        case "games":
            let s = load()
            for g in s.games { print("\(g.id)\t\(g.name)\t\(g.executable)") }
        case "launch":
            let name = args.dropFirst().joined(separator: " ")
            guard !name.isEmpty else { fputs("Falta game-id|name\n", stderr); exit(2) }
            let s = load()
            guard let g = s.games.first(where: { $0.id == name || $0.name == name }) else {
                fputs("Juego no encontrado: \(name)\n", stderr); exit(3)
            }
            do {
                let res = try Launcher.launch(game: g, settings: s)
                print("PID \(res.pid ?? -1)")
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr); exit(1)
            }
        default:
            usage(); exit(2)
        }
    }
}
