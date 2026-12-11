import Foundation

enum Detector {
    static func resolveLocalPaths(for projects: [HubProject], roots: [String]) -> [HubProject] {
        projects.map { p in
            var copy = p
            copy.localPath = GitHubProjects.resolveLocalPath(for: p, roots: roots)
            return copy
        }
    }

    static func knownLocalProjects(roots: [String]) -> [HubProject] {
        // Fallback mínimo: proyectos conocidos de la colección.
        let names = ["MacProt", "TheCastleHUD", "TheCastlesGamingHub"]
        let fm = FileManager.default
        var out: [HubProject] = []
        for name in names {
            var local: String? = nil
            for root in roots {
                let c = (root as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: c, isDirectory: &isDir), isDir.boolValue { local = c; break }
            }
            let desc: String
            switch name {
            case "MacProt": desc = "Runtime tipo Proton (Wine+GE) con NVK/NullMoth para macOS."
            case "TheCastleHUD": desc = "HUD nativo para macOS (FPS/frametime/overlay)."
            case "TheCastlesGamingHub": desc = "Hub de proyectos gaming de TheCastleDev."
            default: desc = "Proyecto gaming de TheCastleDev."
            }
            out.append(HubProject(name: name, fullName: "TheCastleDev/\(name)", description: desc,
                                  htmlURL: "https://github.com/TheCastleDev/\(name)", homepage: nil,
                                  language: name == "TheCastleHUD" ? "Swift" : "Swift", topics: ["gaming","macos"],
                                  updatedAt: nil, isPrivate: false, stargazersCount: 0, localPath: local))
        }
        return out
    }
}
