import Foundation
import AppKit

enum ProjectActionError: LocalizedError {
    case noLocalPath
    case alreadyInstalled
    case notAGitRepo(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .noLocalPath: return "El proyecto no tiene ruta local."
        case .alreadyInstalled: return "El proyecto ya está instalado."
        case .notAGitRepo(let p): return "La carpeta no es un repo Git: \(p)"
        case .commandFailed(let m): return m
        }
    }
}

struct ProjectHealth: Hashable {
    var summary: String
    var ok: Bool
    var details: [String] = []
}

enum ProjectActions {
    static func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    static func openPath(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    static func openTerminal(at path: String) {
        let script = "tell application \"Terminal\" to do script \"cd " + shellQuote(path) + "\"\n" +
                     "tell application \"Terminal\" to activate"
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if err != nil { openPath(path) }
    }

    static func gitCloneURL(for project: HubProject) -> String { project.effectiveCloneURL }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func copyToClipboard(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    static func defaultInstallRoot(settings: HubSettings) -> String {
        settings.localRoots.first ?? (NSHomeDirectory() + "/Documents/Programacion/Generic")
    }

    static func installPath(for project: HubProject, settings: HubSettings) -> String {
        if let p = project.managedInstallPath, !p.isEmpty { return p }
        return (defaultInstallRoot(settings: settings) as NSString).appendingPathComponent(project.name)
    }

    @discardableResult
    static func run(_ launchPath: String, _ args: [String], cwd: String? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        let text = ((String(data: outData, encoding: .utf8) ?? "") + (String(data: errData, encoding: .utf8) ?? ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if p.terminationStatus != 0 {
            throw ProjectActionError.commandFailed(text.isEmpty ? "Comando falló (\(p.terminationStatus))" : text)
        }
        return text
    }

    static func install(_ project: HubProject, settings: HubSettings) throws -> String {
        let dest = installPath(for: project, settings: settings)
        let root = (dest as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: dest) {
            throw ProjectActionError.alreadyInstalled
        }
        return try run("/usr/bin/env", ["git", "clone", gitCloneURL(for: project), dest], cwd: root)
    }

    static func update(_ project: HubProject) throws -> String {
        guard let path = project.localPath else { throw ProjectActionError.noLocalPath }
        guard FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) else {
            throw ProjectActionError.notAGitRepo(path)
        }
        _ = try? run("/usr/bin/env", ["git", "fetch", "--all", "--prune"], cwd: path)
        return try run("/usr/bin/env", ["git", "pull", "--ff-only"], cwd: path)
    }

    static func removeLocal(_ project: HubProject, settings: HubSettings) throws {
        guard let path = project.localPath else { throw ProjectActionError.noLocalPath }
        let fm = FileManager.default
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.path
        let allowed = settings.localRoots.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            + [HubSettings.supportDir, (NSHomeDirectory() + "/MacProt/Sources")]
        guard allowed.contains(where: { resolved == URL(fileURLWithPath: $0).standardizedFileURL.path || resolved.hasPrefix(URL(fileURLWithPath: $0).standardizedFileURL.path + "/") }) else {
            throw ProjectActionError.commandFailed("Por seguridad no se quita fuera de raíces permitidas: \(resolved)")
        }
        var resulting: NSURL?
        do {
            try fm.trashItem(at: URL(fileURLWithPath: resolved), resultingItemURL: &resulting)
        } catch {
            guard fm.fileExists(atPath: (resolved as NSString).appendingPathComponent(".git")) else {
                throw ProjectActionError.notAGitRepo(resolved)
            }
            try fm.removeItem(atPath: resolved)
        }
    }

    static func hasUpdate(_ project: HubProject) -> Bool? {
        guard let path = project.localPath else { return nil }
        let gitDir = (path as NSString).appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-C", path, "status", "-sb"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run(); p.waitUntilExit() } catch { return nil }
        let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if s.contains("behind ") { return true }
        return false
    }

    static func health(for project: HubProject) -> ProjectHealth {
        switch project.kind {
        case .steamPatch:
            return millennialHealth(project)
        case .normal:
            guard let path = project.localPath else {
                return ProjectHealth(summary: "No instalado", ok: false, details: ["No hay copia local."])
            }
            var details: [String] = ["Ruta: \(path)"]
            let git = FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git"))
            details.append(git ? "Git: OK" : "Git: no es repo")
            return ProjectHealth(summary: git ? "Local OK" : "Local sin Git", ok: git, details: details)
        }
    }

    private static func millennialHealth(_ project: HubProject) -> ProjectHealth {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let steam = home + "/Library/Application Support/Steam"
        let steamApp = "/Applications/Steam.app"
        let millennium = home + "/Library/Application Support/Millennium"
        var details: [String] = []
        var ok = true

        let steamExists = fm.fileExists(atPath: steamApp) || fm.fileExists(atPath: steam)
        details.append("Steam: \(steamExists ? "detectado" : "no detectado")")
        if !steamExists { ok = false }

        let patchPath = project.localPath
        details.append("Patch fuente: \(patchPath ?? "no instalado")")
        if patchPath == nil { ok = false }

        // señales típicas de instalación de Millennium/macOS
        let signals = [
            steam + "/millennium",
            millennium,
            steam + "/Steam.AppBundle/Steam/Contents/MacOS/millennium",
            "/usr/local/lib/millennium",
        ]
        let found = signals.filter { fm.fileExists(atPath: $0) }
        if found.isEmpty {
            details.append("Parche aplicado en Steam: NO (por eso no aparece en Steam)")
            details.append("Acción: pulsa 'Parchear Steam' (instala/actualiza la fuente primero). Cierra Steam antes.")
            ok = false
        } else {
            details.append("Instalación en Steam: detectada")
            details.append(contentsOf: found.map { "· \($0)" })
        }

        if let patchPath {
            let buildSh = (patchPath as NSString).appendingPathComponent("scripts/macos/build_macos.sh")
            let installSh = (patchPath as NSString).appendingPathComponent("scripts/macos/install_macos.sh")
            details.append("build_macos.sh: \(fm.fileExists(atPath: buildSh) ? "sí" : "no")")
            details.append("install_macos.sh: \(fm.fileExists(atPath: installSh) ? "sí" : "no")")
        }

        details.append("Nota: clonar la fuente NO aplica el parche. En macOS puede requerir port/validación real (Intel/Silicon).")
        return ProjectHealth(summary: ok ? "Detectado en Steam" : "No aplicado a Steam", ok: ok, details: details)
    }

    static func patchSteam(_ project: HubProject) throws -> String {
        guard let path = project.localPath else { throw ProjectActionError.noLocalPath }
        let script = (path as NSString).appendingPathComponent("scripts/macos/install_macos.sh")
        guard FileManager.default.fileExists(atPath: script) else {
            throw ProjectActionError.commandFailed("No existe scripts/macos/install_macos.sh en \(path)")
        }

        var log = ""
        // 0) Backup del Steam original (hub) antes de tocar nada.
        let steamApp = "/Applications/Steam.app"
        let steamBin = steamApp + "/Contents/MacOS/steam_osx"
        let backupRoot = NSHomeDirectory() + "/Library/Application Support/TheCastleHub/Backups/Steam"
        let backupBin = backupRoot + "/steam_osx.original"
        let fm = FileManager.default
        if fm.fileExists(atPath: steamBin) {
            try? fm.createDirectory(atPath: backupRoot, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: backupBin) {
                do {
                    try fm.copyItem(atPath: steamBin, toPath: backupBin)
                    log += "Backup Steam original (hub): \(backupBin)\n"
                } catch {
                    log += "AVISO: no se pudo crear backup del binario de Steam: \(error.localizedDescription)\n"
                }
            } else {
                log += "Backup Steam original ya existía: \(backupBin)\n"
            }
        } else {
            log += "AVISO: no se encontró binario de Steam para backup en \(steamBin)\n"
        }

        // 1) Cerrar Steam (pedido explícito del usuario)
        _ = try? run("/usr/bin/osascript", ["-e", "tell application id \"com.valvesoftware.steam\" to quit"])
        _ = try? run("/usr/bin/osascript", ["-e", "tell application \"Steam\" to quit"])
        _ = try? run("/bin/sleep", ["2"])
        _ = try? run("/usr/bin/pkill", ["-x", "steam_osx"])
        _ = try? run("/usr/bin/pkill", ["-f", "Steam Helper"])
        _ = try? run("/bin/sleep", ["1"])
        log += "Steam cerrado (solicitado).\n"

        func launchSteam() {
            let candidates = [
                "/Applications/Steam.app",
                "/Applications/Steam Millennium.app",
                NSHomeDirectory() + "/Applications/Steam Millennium.app"
            ]
            if let app = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
                _ = try? run("/usr/bin/open", ["-a", app])
                log += "\nSteam iniciado: \(app)"
            } else {
                log += "\nNo se encontró app de Steam para iniciar."
            }
        }

        // 2) Aplicar parche/instalación (modo overlap sobre Steam.app, con backup)
        do {
            let out = try run("/bin/bash", [script], cwd: path)
            log += out
            launchSteam()
            return log
        } catch {
            log += "\nError al parchear: \(error.localizedDescription)"
            launchSteam()
            throw ProjectActionError.commandFailed(log)
        }
    }

    static func restoreSteamOriginal() throws -> String {
        let steamApp = "/Applications/Steam.app"
        let steamBin = steamApp + "/Contents/MacOS/steam_osx"
        let backupRoot = NSHomeDirectory() + "/Library/Application Support/TheCastleHub/Backups/Steam"
        let backupBin = backupRoot + "/steam_osx.original"
        let fm = FileManager.default
        guard fm.fileExists(atPath: backupBin) else {
            throw ProjectActionError.commandFailed("No hay backup del Steam original en \(backupBin)")
        }
        _ = try? run("/usr/bin/osascript", ["-e", "tell application id \"com.valvesoftware.steam\" to quit"])
        _ = try? run("/usr/bin/osascript", ["-e", "tell application \"Steam\" to quit"])
        _ = try? run("/bin/sleep", ["2"])
        _ = try? run("/usr/bin/pkill", ["-x", "steam_osx"])
        _ = try? run("/usr/bin/pkill", ["-f", "Steam Helper"])
        _ = try? run("/bin/sleep", ["1"])
        if fm.fileExists(atPath: steamBin) { try? fm.removeItem(atPath: steamBin) }
        try fm.copyItem(atPath: backupBin, toPath: steamBin)
        _ = try? run("/bin/chmod", ["+x", steamBin])
        // limpiar symlinks millennium dentro de Steam.app
        let macosDir = steamApp + "/Contents/MacOS"
        for name in ["libmillennium.dylib","libmillennium_hhx64.dylib","libmillennium_child_hook.dylib","libmillennium_bootstrap.dylib"] {
            let p = macosDir + "/" + name
            if (try? fm.destinationOfSymbolicLink(atPath: p)) != nil || fm.fileExists(atPath: p) {
                // remove only symlinks or known artifacts
                if (try? fm.destinationOfSymbolicLink(atPath: p)) != nil { try? fm.removeItem(atPath: p) }
            }
        }
        _ = try? run("/usr/bin/open", ["-a", steamApp])
        return "Steam original restaurado desde backup y abierto.\nBackup: \(backupBin)"
    }
}
