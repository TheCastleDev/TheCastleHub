import Foundation

func usage() {
    print("""
    thecastlehub - TheCastleHub CLI

    Uso:
      thecastlehub status
      thecastlehub projects
      thecastlehub refresh
      thecastlehub open <name>
      thecastlehub clone <name>
      thecastlehub millennium-repair [--no-launch]
      thecastlehub millennium-reinstall [--no-launch]
    """)
}

func loadSettings() -> HubSettings { HubSettings.load() }

func loadProjects() -> [HubProject] {
    let s = loadSettings()
    let cached = GitHubProjects.loadCache()
    let base = cached.isEmpty ? Detector.knownLocalProjects(roots: s.localRoots) : cached
    let all = Detector.merge(primary: base, extra: Detector.extraProjects())
    return Detector.resolveLocalPaths(for: all, roots: s.localRoots)
}

@main
struct CastleHubCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else { usage(); return }
        let s = loadSettings()

        switch cmd {
        case "status":
            let projects = loadProjects()
            let local = projects.filter { $0.localPath != nil }.count
            print("config: \(HubSettings.configPath)")
            print("cache: \(HubSettings.cachePath)")
            print("projects: \(projects.count)")
            print("local: \(local)")
            print("lastRefresh: \(s.lastRefresh?.description ?? "-")")
        case "projects":
            for p in loadProjects() {
                let local = p.localPath ?? "-"
                print("\(p.name)\t\(p.fullName)\t\(local)\t\(p.htmlURL)")
            }
        case "refresh":
            do {
                let fetched = try await GitHubProjects.fetchGamingProjects(user: "TheCastleDev")
                let merged = Detector.resolveLocalPaths(for: fetched, roots: s.localRoots)
                GitHubProjects.saveCache(merged)
                print("ok\t\(merged.count)")
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        case "open":
            let name = args.dropFirst().joined(separator: " ")
            guard let p = loadProjects().first(where: { $0.name.lowercased() == name.lowercased() || $0.fullName.lowercased() == name.lowercased() }) else {
                fputs("Proyecto no encontrado: \(name)\n", stderr); exit(2)
            }
            print(p.htmlURL)
            ProjectActions.openURL(p.htmlURL)
        case "clone":
            let name = args.dropFirst().joined(separator: " ")
            guard let p = loadProjects().first(where: { $0.name.lowercased() == name.lowercased() || $0.fullName.lowercased() == name.lowercased() }) else {
                fputs("Proyecto no encontrado: \(name)\n", stderr); exit(2)
            }
            print("git clone \(ProjectActions.gitCloneURL(for: p))")
        case "millennium-repair":
            guard let project = loadProjects().first(where: { $0.kind == .steamPatch }) else {
                fputs("No se encontró el proyecto Millennium.\n", stderr); exit(2)
            }
            let shouldLaunch = !args.contains("--no-launch")
            do {
                print(try ProjectActions.patchSteam(project, launchAfter: shouldLaunch))
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        case "millennium-reinstall":
            guard let project = loadProjects().first(where: { $0.kind == .steamPatch }) else {
                fputs("No se encontró el proyecto Millennium.\n", stderr); exit(2)
            }
            let shouldLaunch = !args.contains("--no-launch")
            do {
                // Restaura Steam desde el backup verificado y vuelve a integrar el payload
                // incluido en esta copia del Hub. Así se pueden aplicar builds con el mismo
                // tag de git pero distinto hash de parche macOS.
                print(try ProjectActions.restoreSteamOriginal(project, launchAfter: false))
                print(try ProjectActions.patchSteam(project, launchAfter: shouldLaunch))
            } catch {
                fputs("error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        default:
            usage(); exit(2)
        }
    }
}
