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
        if err != nil {
            openPath(path)
        }
    }

    static func gitCloneURL(for project: HubProject) -> String {
        "https://github.com/\(project.fullName).git"
    }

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
        (defaultInstallRoot(settings: settings) as NSString).appendingPathComponent(project.name)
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
        let text = (String(data: outData, encoding: .utf8) ?? "") + (String(data: errData, encoding: .utf8) ?? "")
        if p.terminationStatus != 0 {
            throw ProjectActionError.commandFailed(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Comando falló (\(p.terminationStatus))" : text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return text
    }

    static func install(_ project: HubProject, settings: HubSettings) throws -> String {
        let root = defaultInstallRoot(settings: settings)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let dest = installPath(for: project, settings: settings)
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
        // fetch + pull --ff-only; si falla, devolvemos error visible.
        _ = try run("/usr/bin/env", ["git", "fetch", "--all", "--prune"], cwd: path)
        return try run("/usr/bin/env", ["git", "pull", "--ff-only"], cwd: path)
    }

    static func removeLocal(_ project: HubProject, settings: HubSettings) throws {
        guard let path = project.localPath else { throw ProjectActionError.noLocalPath }
        let fm = FileManager.default
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.path
        // seguridad: solo borrar dentro de raíces conocidas
        let allowed = settings.localRoots.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        guard allowed.contains(where: { resolved == $0 || resolved.hasPrefix($0 + "/") }) else {
            throw ProjectActionError.commandFailed("Por seguridad solo se quitan proyectos dentro de: \(allowed.joined(separator: ", "))")
        }
        // preferir mover a papelera
        var resulting: NSURL?
        do {
            try fm.trashItem(at: URL(fileURLWithPath: resolved), resultingItemURL: &resulting)
        } catch {
            // fallback duro solo si es git repo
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
        // "## main...origin/main [behind 2]" o [ahead 1, behind 1]
        if s.contains("behind ") { return true }
        if s.contains("ahead ") || s.contains("...") { return false }
        return false
    }
}
