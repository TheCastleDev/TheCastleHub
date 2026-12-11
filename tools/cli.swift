import Foundation

func usage() {
    print("""
    thecastlegub - TheCastle's GamingHub CLI

    Uso:
      thecastlegub status
      thecastlegub projects
      thecastlegub refresh
      thecastlegub open <name>
      thecastlegub clone <name>
    """)
}

func loadSettings() -> HubSettings { HubSettings.load() }

func loadProjects() -> [HubProject] {
    let s = loadSettings()
    let cached = GitHubProjects.loadCache()
    let base = cached.isEmpty ? Detector.knownLocalProjects(roots: s.localRoots) : cached
    return Detector.resolveLocalPaths(for: base, roots: s.localRoots)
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
        default:
            usage(); exit(2)
        }
    }
}
