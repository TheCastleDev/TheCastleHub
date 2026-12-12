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
            out.append(HubProject(name: name, fullName: "TheCastleDev/\(name)", description: desc,
                                  htmlURL: "https://github.com/TheCastleDev/\(name)", homepage: nil,
                                  language: "Swift", topics: ["gaming", "macos"],
                                  updatedAt: nil, isPrivate: false, stargazersCount: 0, localPath: local))
        }
        return out
    }

    static func extraProjects() -> [HubProject] {
        // Millennial: gestionado como parche/fuente (no es repo gaming de TheCastleDev).
        let managed = NSHomeDirectory() + "/MacProt/Sources/Millennium"
        let blenderManaged = NSHomeDirectory() + "/Documents/Programacion/Generic/Blender-NVMTL"
        return [
            HubProject(
                name: "Millennial",
                fullName: "SteamHomebrew/Millennium",
                description: "Patcher/plugin framework para el cliente Steam. Se gestiona aquí como parche (instalar/actualizar/quitar) y checkeo de salud; requiere port/validación macOS.",
                htmlURL: "https://github.com/shdwmtr/millennium",
                homepage: "https://steambrew.app",
                language: "C++",
                topics: ["steam", "patch", "macos", "plugins"],
                updatedAt: nil,
                isPrivate: false,
                stargazersCount: 0,
                localPath: nil,
                kind: .steamPatch,
                cloneURL: "https://github.com/shdwmtr/millennium.git",
                managedInstallPath: managed,
                category: .gaming
            ),
            HubProject(
                name: "Blender-NVMTL",
                fullName: "TheCastleDev/Blender-NVMTL",
                description: "Patcher de Blender para GPUs NVIDIA con NVMTL (Hackintosh/macOS).",
                htmlURL: "https://github.com/TheCastleDev/Blender-NVMTL",
                homepage: nil,
                language: "Swift",
                topics: ["blender", "nvmtl", "macos", "patch"],
                updatedAt: nil,
                isPrivate: false,
                stargazersCount: 0,
                localPath: nil,
                kind: .normal,
                cloneURL: "https://github.com/TheCastleDev/Blender-NVMTL.git",
                managedInstallPath: blenderManaged,
                category: .other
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
