import Foundation

enum Detector {
    static func resolveLocalPaths(for projects: [HubProject], roots: [String]) -> [HubProject] {
        projects.map { p in
            var copy = p
            if let managed = p.managedInstallPath, !managed.isEmpty, FileManager.default.fileExists(atPath: managed) {
                copy.localPath = managed
            } else {
                copy.localPath = GitHubProjects.resolveLocalPath(for: p, roots: roots)
            }
            copy.applicationPath = installedApplicationPath(for: p.name)
            return copy
        }
    }

    static func knownLocalProjects(roots: [String]) -> [HubProject] {
        // Fallback mínimo: proyectos conocidos de la colección.
        let names = ["MacProt", "TheCastleHUD", "TheCastleHub"]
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
            case "TheCastleHub": desc = "Hub de proyectos de TheCastleDev."
            default: desc = "Proyecto de TheCastleDev."
            }
            let installedApp = installedApplicationPath(for: name)
            out.append(HubProject(name: name, fullName: "TheCastleDev/\(name)", description: desc,
                                  htmlURL: "https://github.com/TheCastleDev/\(name)", homepage: nil,
                                  language: "Swift", topics: ["gaming", "macos"],
                                  updatedAt: nil, isPrivate: false, stargazersCount: 0, localPath: local,
                                  applicationPath: installedApp))
        }
        return out
    }


    private static func installedApplicationPath(for projectName: String) -> String? {
        let fm = FileManager.default
        let apps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let aliases: [String: [String]] = [
            "macprot": ["MacProt Manager.app", "MacProt.app"],
            "thecastlehub": ["TheCastleHub.app", "TheCastlesGamingHub.app"],
            "thecastlehud": ["TheCastleHUD.app"],
            "blender-nvmtl": ["BlenderNVMTL Manager.app", "BlenderNVMTL.app"]
        ]
        let key = projectName.lowercased()
        let candidates = aliases[key] ?? [projectName + ".app"]
        for candidate in candidates {
            let path = apps.appendingPathComponent(candidate, isDirectory: true).path
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return path
            }
        }
        return nil
    }

    static func extraProjects() -> [HubProject] {
        // Millennium: gestionado como parche/fuente (no es repo gaming de TheCastleDev).
        let managed = NSHomeDirectory() + "/MacProt/Sources/Millennium"
        return [
            HubProject(
                name: "Millennium",
                fullName: "SteamClientHomebrew/Millennium",
                description: "Framework de Steam Client Homebrew para temas y plugins. El hub gestiona el checkout local de Millennium en MacProt y su build macOS Intel.",
                htmlURL: "https://github.com/SteamClientHomebrew/Millennium",
                homepage: "https://steambrew.app",
                language: "C++",
                topics: ["steam", "patch", "macos", "plugins"],
                updatedAt: nil,
                isPrivate: false,
                stargazersCount: 0,
                localPath: nil,
                kind: .steamPatch,
                cloneURL: "https://github.com/SteamClientHomebrew/Millennium.git",
                managedInstallPath: managed,
                category: .gaming
            )
        ]
    }

    static func merge(primary: [HubProject], extra: [HubProject]) -> [HubProject] {
        var seen = Set<String>()
        var out: [HubProject] = []
        for p in primary + extra {
            let key = p.id.lowercased()
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(p)
        }
        return out
    }
}
