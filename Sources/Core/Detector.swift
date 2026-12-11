import Foundation

enum Detector {
    static func macProtRuntimes() -> [MacProtRuntime] {
        let fm = FileManager.default
        var roots: [String] = []
        let home = NSHomeDirectory()
        roots.append(home + "/Library/Application Support/MacProt/Runtimes")
        // junto a apps comunes
        roots.append("/Applications/MacProt Manager.app/../Runtimes")
        // build local del repo MacProt si existe
        roots.append(home + "/Documents/Programacion/Generic/MacProt/build/Runtimes")

        var found: [MacProtRuntime] = []
        var seen = Set<String>()
        for root in roots.map({ ($0 as NSString).standardizingPath }) {
            guard fm.fileExists(atPath: root), let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in names {
                let dir = root + "/" + name
                let wine = dir + "/bin/wine64"
                let wineAlt = dir + "/bin/wine"
                let realWine = fm.isExecutableFile(atPath: wine) ? wine : (fm.isExecutableFile(atPath: wineAlt) ? wineAlt : "")
                guard !realWine.isEmpty, fm.fileExists(atPath: dir + "/MacProtInfo.json") || fm.fileExists(atPath: dir + "/bin") else { continue }
                let rp = (dir as NSString).standardizingPath
                if seen.contains(rp) { continue }
                seen.insert(rp)
                found.append(MacProtRuntime(name: name, path: dir, winePath: realWine))
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
    }

    static func theCastleHUDInstalls() -> [HudInstall] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let candidates = [
            "/Applications/TheCastleHUD.app",
            home + "/Applications/TheCastleHUD.app",
            home + "/Documents/Programacion/Generic/TheCastleHUD/build/TheCastleHUD.app",
            "/usr/local/bin/thecastlehud",
            "/opt/homebrew/bin/thecastlehud",
        ]
        return candidates.compactMap { p in
            let rp = (p as NSString).standardizingPath
            guard fm.fileExists(atPath: rp) else { return nil }
            return HudInstall(name: (rp as NSString).lastPathComponent, path: rp)
        }
    }

    static func steamApps() -> [String] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let roots = [
            home + "/Library/Application Support/Steam/steamapps/common",
            home + "/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common",
        ]
        var out: [String] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for n in names { out.append(root + "/" + n) }
        }
        return out
    }
}
