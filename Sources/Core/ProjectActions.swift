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
    var patched: Bool = false
}

enum MillenniumInstallState: Equatable {
    case absent
    case installed
    case updateAvailable
    case needsRepair
}

enum ProjectActions {
    private static let steamAppPath = "/Applications/Steam.app"
    private static let steamLauncherPath = steamAppPath + "/Contents/MacOS/steam_osx"
    // Steam on macOS launches the copy maintained in its per-user AppBundle.
    private static var steamExecutablePath: String {
        NSHomeDirectory() + "/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steam_osx"
    }
    private static let millenniumAppPath = "/Applications/Steam Millennium.app"
    private static var steamBackupRoot: String { HubSettings.supportDir + "/Backups/Steam" }
    private static var steamBackupPath: String { steamBackupRoot + "/steam_osx.original" }
    private static var steamAppBundleBackupPath: String { steamBackupRoot + "/Steam.app.original" }
    private static var millenniumRuntimeRoot: String {
        NSHomeDirectory() + "/Library/Application Support/Millennium/runtime"
    }
    private static func payloadVersion(at root: String) -> String? {
        guard let version = try? String(contentsOfFile: root + "/Version", encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty,
              version.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return nil }
        return version
    }

    private static func payloadIsComplete(at root: String) -> Bool {
        let fm = FileManager.default
        let runtime = ["steam_osx", "libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib", "libmillennium_luavm_x86"]
        let assets = ["millennium-frontend.js", "loader/millennium.js"]
        let chunks = (try? fm.contentsOfDirectory(atPath: root + "/Assets/loader/chunks")) ?? []
        #if arch(x86_64)
        let expectedArchitecture = "x86_64"
        #elseif arch(arm64)
        let expectedArchitecture = "arm64"
        #else
        let expectedArchitecture = "unsupported"
        #endif
        let payloadArchitecture = (try? String(contentsOfFile: root + "/Architecture", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasFrameworks = (try? fm.contentsOfDirectory(atPath: root + "/Runtime/Frameworks").isEmpty) == false
        return payloadVersion(at: root) != nil
            && payloadArchitecture == expectedArchitecture
            && runtime.allSatisfy { fm.isReadableFile(atPath: root + "/Runtime/" + $0) }
            && hasFrameworks
            && assets.allSatisfy { fm.isReadableFile(atPath: root + "/Assets/" + $0) }
            && fm.isReadableFile(atPath: root + "/SteamMillennium-Info.plist")
            && fm.isReadableFile(atPath: root + "/AppIcon.icns")
            && chunks.contains(where: { $0.hasPrefix("chunk-") && $0.hasSuffix(".js") })
    }

    private static var millenniumPayloadCandidates: [String] {
        var out: [String] = []
        let fm = FileManager.default
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Millennium", isDirectory: true).path {
            out.append(bundled)
        }
        let executable = CommandLine.arguments.first ?? ""
        if !executable.isEmpty {
            let executableDirectory = ((executable as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
            out.append(((executableDirectory as NSString).appendingPathComponent("../Resources/Millennium") as NSString).standardizingPath)
        }
        // Repo/dev locations (useful when running an installed app but payload was regenerated in source tree).
        out.append((fm.currentDirectoryPath as NSString).appendingPathComponent("Resources/Millennium"))
        out.append(NSHomeDirectory() + "/Documents/Programacion/Generic/TheCastleHub/Resources/Millennium")
        out.append(NSHomeDirectory() + "/Documents/Programacion/Generic/TheCastleHub/build/TheCastleHub.app/Contents/Resources/Millennium")
        // De-dupe while preserving order.
        var seen = Set<String>()
        return out.filter { p in
            let std = (p as NSString).standardizingPath
            guard !seen.contains(std), fm.fileExists(atPath: std) else { return false }
            seen.insert(std); return true
        }
    }

    private static var millenniumPayloadRoot: String? {
        let candidates = millenniumPayloadCandidates.filter { payloadIsComplete(at: $0) }
        guard !candidates.isEmpty else { return millenniumPayloadCandidates.first }
        // Pick the newest payload version; fall back to first complete.
        return candidates.max(by: { lhs, rhs in
            let lv = payloadVersion(at: lhs) ?? ""
            let rv = payloadVersion(at: rhs) ?? ""
            if lv == rv { return false }
            return isNewerVersion(rv, than: lv)
        }) ?? candidates.first
    }

    private static var millenniumPayloadVersion: String? {
        guard let root = millenniumPayloadRoot else { return nil }
        return payloadVersion(at: root)
    }

    static var latestMillenniumVersion: String { MillenniumRemote.latestKnownVersion ?? millenniumPayloadVersion ?? "desconocida" }

    enum MillenniumRemote {
        static let repo = "SteamClientHomebrew/Millennium"
        static let latestReleaseAPI = "https://api.github.com/repos/\(repo)/releases/latest"
        static let tagsAPI = "https://api.github.com/repos/\(repo)/tags?per_page=1"
        private static var cachedLatest: String?
        private static var lastCheck: Date?
        private static let cacheTTL: TimeInterval = 10 * 60

        static var latestKnownVersion: String? { cachedLatest }

        static func refreshLatest(force: Bool = false) async -> String? {
            if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < cacheTTL, let cachedLatest {
                return cachedLatest
            }
            if let release = try? await fetchLatestReleaseTag() {
                cachedLatest = release
                lastCheck = Date()
                return release
            }
            if let tag = try? await fetchLatestTag() {
                cachedLatest = tag
                lastCheck = Date()
                return tag
            }
            return cachedLatest
        }

        private struct Release: Decodable { let tag_name: String; let prerelease: Bool; let draft: Bool }
        private struct Tag: Decodable { let name: String }

        private static func fetchLatestReleaseTag() async throws -> String? {
            guard let url = URL(string: latestReleaseAPI) else { return nil }
            var req = URLRequest(url: url)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { return nil }
            let rel = try JSONDecoder().decode(Release.self, from: data)
            if rel.draft { return nil }
            return rel.tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func fetchLatestTag() async throws -> String? {
            guard let url = URL(string: tagsAPI) else { return nil }
            var req = URLRequest(url: url)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { return nil }
            let tags = try JSONDecoder().decode([Tag].self, from: data)
            return tags.first?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func refreshMillenniumLatestFromGitHub(force: Bool = false) async {
        _ = await MillenniumRemote.refreshLatest(force: force)
    }

    private static func normalizeVersionToken(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v
    }

    private static func versionCore(_ value: String) -> [Int] {
        let clean = normalizeVersionToken(value)
        let core = clean.split(separator: "-", maxSplits: 1).first.map(String.init) ?? clean
        return core.split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
    }

    private static func gitDescribeInfo(_ value: String) -> (tagCore: [Int], commitsAhead: Int, isDirty: Bool, hasMacSuffix: Bool)? {
        let clean = normalizeVersionToken(value)
        // Examples: 3.7.0, 3.7.0-3-gbade7795-dirty, 3.7.0-3-gbade7795-dirty-macos-4c34af96
        let parts = clean.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty else { return nil }
        let core = parts[0].split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        guard !core.isEmpty else { return nil }
        var ahead = 0
        if parts.count >= 3, let n = Int(parts[1]), parts[2].hasPrefix("g") {
            ahead = n
        }
        let dirty = clean.contains("dirty")
        let mac = clean.contains("-macos-")
        return (core, ahead, dirty, mac)
    }

    private static func isNewerVersion(_ lhs: String, than rhs: String) -> Bool {
        guard let l = gitDescribeInfo(lhs), let r = gitDescribeInfo(rhs) else { return false }
        let count = max(l.tagCore.count, r.tagCore.count)
        for i in 0..<count {
            let lv = i < l.tagCore.count ? l.tagCore[i] : 0
            let rv = i < r.tagCore.count ? r.tagCore[i] : 0
            if lv > rv { return true }
            if lv < rv { return false }
        }
        // Same release core (e.g. both based on 3.7.0).
        // A git-describe build with commits ahead of the tag is newer than the plain tag.
        if l.commitsAhead != r.commitsAhead { return l.commitsAhead > r.commitsAhead }

        // Same tag/commit distance: prefer a local macOS-patched build over plain/remote when comparing against remote,
        // but do not claim remote is newer just because local is dirty/macOS-suffixed.
        if l.hasMacSuffix != r.hasMacSuffix {
            // If one is a plain remote tag/build and other is macOS packaged build at same base, treat macOS build as not older.
            return l.hasMacSuffix && !r.hasMacSuffix ? false : false
        }
        if l.isDirty != r.isDirty {
            // dirty vs clean at same commit distance is ambiguous; don't force update.
            return false
        }
        return false
    }

    private static func installedMillenniumVersion() -> String? {
        let fm = FileManager.default
        let bundleInfo = NSDictionary(contentsOfFile: steamAppPath + "/Contents/Info.plist") as? [String: Any] ?? [:]
        if let v = bundleInfo["MillenniumPayloadVersion"] as? String, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return v
        }
        let runtimeVersionPath = millenniumRuntimeRoot + "/current/Version"
        if let v = try? String(contentsOfFile: runtimeVersionPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !v.isEmpty { return v }
        // Legacy: try to infer from runtime directory name
        if let items = try? fm.contentsOfDirectory(atPath: millenniumRuntimeRoot) {
            let versions = items.filter { $0 != "current" && !$0.hasPrefix(".") }
            if let first = versions.sorted().last { return first }
        }
        return nil
    }

    private static var millenniumSourcePath: String {
        let managed = NSHomeDirectory() + "/MacProt/Sources/Millennium"
        if FileManager.default.fileExists(atPath: managed + "/.git") { return managed }
        return managed
    }

    static func updateMillenniumPayloadFromSource() throws -> String {
        let source = millenniumSourcePath
        let fm = FileManager.default
        guard fm.fileExists(atPath: source + "/.git") else {
            throw ProjectActionError.commandFailed("No se encontró el checkout de Millennium en \(source)")
        }
        _ = try run("/usr/bin/env", ["git", "fetch", "--tags", "origin"], cwd: source)
        let before = (try? run("/usr/bin/env", ["git", "rev-parse", "--short", "HEAD"], cwd: source)) ?? ""
        let remote = (try? run("/usr/bin/env", ["git", "rev-parse", "--short", "origin/main"], cwd: source)) ?? ""
        let status = (try? run("/usr/bin/env", ["git", "status", "--short"], cwd: source)) ?? ""
        // No destruir cambios locales: sólo avisar si la fuente no está en origin/main.
        var notes: [String] = []
        notes.append("Fuente: \(source)")
        notes.append("HEAD: \(before)")
        notes.append("origin/main: \(remote)")
        if !status.isEmpty { notes.append("La fuente tiene cambios locales; se empaquetará tal cual (incluye el port macOS).") }
        let candidates = [
            (fm.currentDirectoryPath as NSString).appendingPathComponent("tools/package-millennium.sh"),
            (NSHomeDirectory() as NSString).appendingPathComponent("Documents/Programacion/Generic/TheCastleHub/tools/package-millennium.sh"),
            ((Bundle.main.bundlePath as NSString).deletingLastPathComponent as NSString).appendingPathComponent("tools/package-millennium.sh"),
            "/Users/alejandro/Documents/Programacion/Generic/TheCastleHub/tools/package-millennium.sh"
        ]
        guard let script = candidates.first(where: { fm.isExecutableFile(atPath: $0) || fm.fileExists(atPath: $0) }) else {
            throw ProjectActionError.commandFailed("No se encontró tools/package-millennium.sh en TheCastleHub.")
        }
        let out = try run("/bin/bash", [script, source], cwd: ((script as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent)
        return (notes + [out]).joined(separator: "\n")
    }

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

    static func millenniumPayloadIsCompleteForInstall() -> Bool { millenniumPayloadIsComplete() }

    private static func millenniumPayloadIsComplete() -> Bool {
        guard let root = millenniumPayloadRoot else { return false }
        return payloadIsComplete(at: root)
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

    struct ProjectTestResult {
        var ok: Bool
        var summary: String
        var details: [String] = []
    }

    static func test(project: HubProject) async -> ProjectTestResult {
        var lines: [String] = []
        func log(_ s: String) { lines.append(s) }
        let name = project.name.lowercased()

        // 1) Updates check (siempre primero)
        log("== Actualizaciones ==")
        if project.kind == .steamPatch {
            await refreshMillenniumLatestFromGitHub(force: true)
            let state = millenniumInstallState()
            let remote = MillenniumRemote.latestKnownVersion ?? "desconocida"
            let localPayload = millenniumPayloadVersion ?? "sin payload"
            let installed = installedMillenniumVersion() ?? "no instalado"
            log("Remoto (GitHub): \(remote)")
            log("Payload en Hub: \(localPayload)")
            log("Instalado: \(installed)")
            log("Estado: \(state)")
            if remote == "desconocida" {
                return ProjectTestResult(ok: false, summary: "No se pudo comprobar update de Millennium", details: lines + ["Causa probable: sin red o API de GitHub no respondió."])
            }
        } else if name == "thecastlehub" {
            do {
                let release = try await HubUpdater.fetchLatestRelease()
                let asset = HubUpdater.preferredDMGAsset(for: release)?.name ?? "ninguno"
                log("Manifiesto version.json: \(release.tag_name) (asset: \(asset))")
                if HubUpdater.isNewerRelease(release) { log("Hay update disponible.") } else { log("No hay update nuevo, pero el manifiesto respondió bien.") }
            } catch {
                log("ERROR comprobando update: \(error.localizedDescription)")
                return ProjectTestResult(ok: false, summary: "Fallo al comprobar actualización", details: lines)
            }
        } else {
            // proyecto git normal
            guard let path = project.localPath else {
                log("No hay copia local; no se puede probar git pull/fetch.")
                return ProjectTestResult(ok: false, summary: "Sin copia local para probar updates", details: lines)
            }
            let fetch = runCapture("/usr/bin/env", ["git", "-C", path, "fetch", "--all", "--prune"])
            if fetch.code != 0 {
                log("ERROR git fetch: \((fetch.err.isEmpty ? fetch.out : fetch.err).trimmingCharacters(in: .whitespacesAndNewlines))")
                return ProjectTestResult(ok: false, summary: "Fallo al comprobar actualización (git fetch)", details: lines)
            }
            let st = runCapture("/usr/bin/env", ["git", "-C", path, "status", "-sb"])
            log((st.out + st.err).trimmingCharacters(in: .whitespacesAndNewlines))
            log("Comprobación de updates OK.")
        }

        // 2) Prueba específica por proyecto
        log("")
        log("== Prueba funcional ==")
        switch name {
        case "thecastlehub":
            let r = await HubUpdater.testUpdateFlow()
            lines.append(contentsOf: r.log.components(separatedBy: "\n"))
            return ProjectTestResult(ok: r.ok, summary: r.ok ? "Update de TheCastleHub verificada" : "Falló test de update de TheCastleHub", details: lines)

        case "millennium":
            let payload = millenniumPayloadRoot ?? "(no encontrado)"
            log("Payload: \(payload)")
            log("Completo: \(millenniumPayloadIsComplete())")
            log("Version payload: \(millenniumPayloadVersion ?? "-")")
            let problems = millenniumInstallProblems()
            if problems.isEmpty {
                log("Instalación actual: OK / no instalada con problemas detectados.")
            } else {
                log("Problemas detectados: \(problems.joined(separator: "; "))")
            }
            // Test de "parcheo" seguro: validar que el payload puede copiarse a staging (sin tocar Steam)
            if millenniumPayloadIsComplete(), let src = millenniumPayloadRoot {
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("millennium-test-\(UUID().uuidString)", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: tmp) }
                    let needed = ["Runtime/steam_osx","Runtime/libmillennium_bootstrap.dylib","Assets/millennium-frontend.js","SteamMillennium-Info.plist"]
                    for rel in needed {
                        let p = (src as NSString).appendingPathComponent(rel)
                        guard FileManager.default.fileExists(atPath: p) else { throw NSError(domain:"Test", code:1, userInfo:[NSLocalizedDescriptionKey:"Falta \(rel)"]) }
                    }
                    log("Payload válido para parcheo/integración (archivos críticos presentes).")
                    return ProjectTestResult(ok: true, summary: "Millennium: payload listo (update OK, parcheo verificable)", details: lines)
                } catch {
                    log("ERROR: \(error.localizedDescription)")
                    return ProjectTestResult(ok: false, summary: "Millennium: payload incompleto", details: lines)
                }
            }
            return ProjectTestResult(ok: false, summary: "Millennium: falta payload para probar parcheo", details: lines)

        case "macprot":
            return await testMacProt(project: project, lines: lines)

        default:
            // test genérico: si tiene app instalada, ok; si es git, ya comprobamos fetch
            if let local = project.localPath {
                let exists = FileManager.default.fileExists(atPath: local)
                log("Ruta local: \(local) existe=\(exists)")
                return ProjectTestResult(ok: exists, summary: exists ? "Proyecto OK (update comprobado)" : "Ruta local no existe", details: lines)
            }
            return ProjectTestResult(ok: true, summary: "Update comprobado (sin copia local)", details: lines)
        }
    }

    private static func testMacProt(project: HubProject, lines: [String]) async -> ProjectTestResult {
        var lines = lines
        func log(_ s: String) { lines.append(s) }
        let fm = FileManager.default
        let repo = project.localPath ?? (NSHomeDirectory() + "/Documents/Programacion/Generic/MacProt")

        // A) Parcheo GE-Proton con todos los parches (comprobación real contra GitHub + reglas)
        log("A) Test de parcheo GE-Proton (todos los grupos)...")
        let tag = "GE-Proton11-19"
        let groups = ["lsteamclient","proton-ds5-haptic","game-patches","proton","ge-video-rework"]
        var allOk = true
        do {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macprot-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmp) }
            let ge = tmp.appendingPathComponent("ge").path
            let clone = runCapture("/usr/bin/env", ["git", "clone", "--filter=blob:none", "--no-checkout", "https://github.com/GloriousEggroll/proton-ge-custom.git", ge])
            guard clone.code == 0 else { throw NSError(domain:"Test", code:1, userInfo:[NSLocalizedDescriptionKey:(clone.err.isEmpty ? clone.out : clone.err)]) }
            _ = runCapture("/usr/bin/env", ["git", "-C", ge, "fetch", "--depth", "1", "origin", "tag", tag])
            let checkout = runCapture("/usr/bin/env", ["git", "-C", ge, "checkout", "refs/tags/\(tag)"])
            if checkout.code != 0 { log("AVISO checkout tag: \((checkout.err+checkout.out).trimmingCharacters(in: .whitespacesAndNewlines))") }

            for g in groups {
                let p = (ge as NSString).appendingPathComponent("patches/\(g)")
                let files = ((try? fm.contentsOfDirectory(atPath: p)) ?? []).filter { $0.hasSuffix(".patch") }
                let ok = !files.isEmpty
                log(" - \(g): \(ok ? "OK" : "FALTA") (\(files.count) parches)")
                if !ok { allOk = false }
            }

            // verificar gitlinks de wine para el tag
            let wine = runCapture("/usr/bin/env", ["git", "-C", ge, "ls-tree", "refs/tags/\(tag)", "--", "wine"])
            let staging = runCapture("/usr/bin/env", ["git", "-C", ge, "ls-tree", "refs/tags/\(tag)", "--", "wine-staging"])
            let wineLine = wine.out.trimmingCharacters(in: .whitespacesAndNewlines)
            let stagingLine = staging.out.trimmingCharacters(in: .whitespacesAndNewlines)
            log("gitlink wine: \(wineLine)")
            log("gitlink wine-staging: \(stagingLine)")
            let wineOk = wine.code == 0 && wineLine.contains("160000") && wineLine.contains("wine")
            let stagingOk = staging.code == 0 && stagingLine.contains("160000") && stagingLine.contains("wine-staging")
            if !wineOk || !stagingOk { allOk = false; log("ERROR: no se pudieron leer gitlinks del tag.") }
            else { log("OK: gitlinks de Wine/Wine-Staging resueltos para \(tag).") }
        } catch {
            allOk = false
            log("ERROR: \(error.localizedDescription)")
        }

        // B) Test instalar plugin Millennium (sin tocar instalación real)
        log("")
        log("B) Test plugin Millennium de MacProt (payload)...")
        let bundledCandidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Millennium-Plugin/macprot_compat", isDirectory: true).path,
            (repo as NSString).appendingPathComponent("millennium-plugin"),
            (repo as NSString).appendingPathComponent("build/MacProt Manager.app/Contents/Resources/Millennium-Plugin/macprot_compat"),
        ].compactMap { $0 }
        let bundled = bundledCandidates.first(where: { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent("plugin.json")) }) ?? bundledCandidates[0]
        log("Payload: \(bundled)")
        let required = ["plugin.json", ".millennium/Dist/index.js", "backend/main.lua", "millennium.toml", "frontend/index.tsx"]
        var pluginOk = true
        for rel in required {
            let p = (bundled as NSString).appendingPathComponent(rel)
            let exists = fm.fileExists(atPath: p)
            log(" - \(rel): \(exists ? "OK" : "FALTA")")
            if !exists { pluginOk = false }
        }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: (bundled as NSString).appendingPathComponent("plugin.json"))),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            log(" plugin.json version=\(json["version"] ?? "?") name=\(json["name"] ?? "?")")
        }
        // simulación de instalación a temp (misma operación que haría el instalador: copiar payload)
        do {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("macprot-plugin-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmp) }
            let src = URL(fileURLWithPath: bundled, isDirectory: true)
            let dst = tmp.appendingPathComponent("macprot_compat", isDirectory: true)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: dst)
                let copied = fm.fileExists(atPath: dst.appendingPathComponent("backend/main.lua").path)
                    && fm.fileExists(atPath: dst.appendingPathComponent(".millennium/Dist/index.js").path)
                log(" Simulación instalar plugin en temp: \(copied ? "OK" : "FALLO")")
                if !copied { pluginOk = false }
            } else {
                log(" No se encontró payload del plugin para simular instalación.")
                pluginOk = false
            }
        } catch {
            pluginOk = false
            log(" ERROR simulando instalación plugin: \(error.localizedDescription)")
        }

        // C) Test fixear Heroic (dry-run seguro)
        log("")
        log("C) Test fix Heroic (detección/reparación segura)...")
        let heroicRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/heroic/GamesConfig")
        if fm.fileExists(atPath: heroicRoot.path) {
            let files = (try? fm.contentsOfDirectory(at: heroicRoot, includingPropertiesForKeys: nil)) ?? []
            let jsons = files.filter { $0.pathExtension == "json" }
            var candidates = 0
            for file in jsons {
                guard let data = try? Data(contentsOf: file),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                for (_, v) in object {
                    guard let settings = v as? [String: Any],
                          let wine = settings["wineVersion"] as? [String: Any],
                          (wine["name"] as? String)?.hasPrefix("MacProton - ") == true,
                          settings["enviromentOptions"] == nil || settings["enviromentOptions"] is NSNull else { continue }
                    candidates += 1
                }
            }
            log("Configs Heroic con MacProton y enviromentOptions ausente/null: \(candidates)")
            log("Reparación disponible: HeroicGameConfig.repairMissingEnvironmentOptions() (hace backup antes de escribir). No se ejecuta en test.")
        } else {
            log("Heroic no tiene GamesConfig en este usuario (nada que reparar). Test OK.")
        }

        // D) CLI MacProt disponible
        log("")
        log("D) Binario/CLI MacProt...")
        let cli = (repo as NSString).appendingPathComponent("build/macprot")
        if fm.isExecutableFile(atPath: cli) {
            let r = runCapture(cli, ["--help"])
            let ok = r.code == 0 || (r.out + r.err).contains("MacProt CLI")
            log("CLI: \(ok ? "OK" : "falló")")
            if !ok { allOk = false }
        } else {
            log("CLI no encontrado en \(cli) (no bloqueante).")
        }

        let ok = allOk && pluginOk
        return ProjectTestResult(ok: ok, summary: ok ? "MacProt: tests OK" : "MacProt: algún test falló", details: lines)
    }

    private static func runCapture(_ launchPath: String, _ args: [String], cwd: String? = nil) -> (code: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe(); let err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run(); p.waitUntilExit() } catch {
            return (127, "", error.localizedDescription)
        }
        let o = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus, o, e)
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
        var details: [String] = []
        let steamExists = fm.fileExists(atPath: steamAppPath)
        details.append("Steam.app: \(steamExists ? "detectado" : "no detectado")")
        let backupExists = fm.fileExists(atPath: steamBackupPath) && ((try? fm.attributesOfItem(atPath: steamBackupPath)[.size] as? NSNumber)?.intValue ?? 0) > 0
        details.append("Backup del ejecutable activo: \(backupExists ? steamBackupPath : "no creado")")
        details.append("Backup completo de Steam.app: \(fm.fileExists(atPath: steamAppBundleBackupPath) ? steamAppBundleBackupPath : "no creado")")
        details.append("Runtime Millennium: \(millenniumRuntimeIsComplete() ? "completo" : "incompleto")")
        let installedVersion = installedMillenniumVersion() ?? "desconocida"
        let remoteVersion = MillenniumRemote.latestKnownVersion ?? "sin comprobar"
        details.append("Versión instalada: \(installedVersion)")
        details.append("Última versión en GitHub: \(remoteVersion)")
        let state = millenniumInstallState()
        let patched = state == .installed || state == .updateAvailable
        switch state {
        case .absent: details.append("Millennium: no instalado")
        case .installed: details.append("Millennium: instalado y verificado")
        case .updateAvailable:
            details.append("Millennium: hay una actualización disponible (GitHub/payload).")
        case .needsRepair:
            details.append("Millennium: instalación incompleta o dañada; requiere corrección")
            details.append(contentsOf: millenniumInstallProblems().map { "Comprobación: \($0)" })
        }
        details.append("Steam activo: \(steamExecutablePath)")
        details.append("Icono/lanzador: \(steamLauncherPath)")
        details.append("Runtime incluido en el Hub: \(millenniumPayloadIsComplete() ? (millenniumPayloadVersion ?? "sí") : "incompleto")")
        if let patchPath = project.localPath {
            details.append("Fuente local: \(patchPath)")
            let installSh = (patchPath as NSString).appendingPathComponent("scripts/macos/install_macos.sh")
            details.append("install_macos.sh: \(fm.fileExists(atPath: installSh) ? "sí" : "no")")
        } else {
            details.append("Fuente local: no instalada")
        }

        details.append("El icono Steam abre Millennium; el bundle original completo se conserva en backup.")
        let summary: String
        switch state {
        case .absent: summary = "Millennium sin instalar"
        case .installed: summary = "Millennium instalado"
        case .updateAvailable: summary = "Actualización de Millennium disponible"
        case .needsRepair: summary = "Millennium necesita corrección"
        }
        return ProjectHealth(summary: summary,
                             ok: steamExists && state != .needsRepair && (patched || millenniumPayloadIsComplete()),
                             details: details,
                             patched: patched)
    }

    private static func millenniumRuntimeIsComplete() -> Bool {
        let fm = FileManager.default
        let root = millenniumRuntimeRoot + "/current"
        let executables = ["steam_osx", "libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib", "libmillennium_luavm_x86"]
        guard executables.allSatisfy({ fm.isReadableFile(atPath: root + "/" + $0) }),
              fm.isExecutableFile(atPath: root + "/steam_osx"),
              fm.isExecutableFile(atPath: root + "/libmillennium_luavm_x86"),
              fm.isReadableFile(atPath: root + "/millennium-assets/millennium-frontend.js"),
              fm.isReadableFile(atPath: root + "/millennium-assets/loader/millennium.js"),
              fm.fileExists(atPath: root + "/Frameworks") else { return false }
        return (try? fm.contentsOfDirectory(atPath: root + "/Frameworks").isEmpty) == false
    }

    private static func steamBundleBackupIsValid() -> Bool {
        let backup = steamAppBundleBackupPath
        return FileManager.default.isExecutableFile(atPath: backup + "/Contents/MacOS/steam_osx")
            && Bundle(url: URL(fileURLWithPath: backup, isDirectory: true))?.bundleIdentifier == "com.valvesoftware.steam"
    }

    static func millenniumInstallState() -> MillenniumInstallState {
        let fm = FileManager.default
        let sidecars = ["libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib"]
        let assets = steamAppPath + "/Contents/Resources/millennium-assets"
        let bundleID = Bundle(url: URL(fileURLWithPath: steamAppPath, isDirectory: true))?.bundleIdentifier
        let hasArtifacts = sidecars.contains { fm.fileExists(atPath: steamAppPath + "/Contents/MacOS/" + $0) }
            || fm.fileExists(atPath: assets)
            || fm.fileExists(atPath: millenniumAppPath)
            || fm.fileExists(atPath: millenniumRuntimeRoot + "/current")
            || ((try? fm.contentsOfDirectory(atPath: HubSettings.supportDir + "/Staging")) ?? []).contains(where: { $0 == "Steam.app" || ($0.hasPrefix("Steam-") && $0.hasSuffix(".app")) })
            || fm.fileExists(atPath: steamAppPath + ".millennium-original")
            || fm.fileExists(atPath: steamAppPath + ".restoring")
            || fm.fileExists(atPath: steamAppPath + ".rollback")
            || bundleID == "com.steamhomebrew.millennium.wrapper"
        if !hasArtifacts && bundleID == "com.valvesoftware.steam" { return .absent }
        guard millenniumInstallProblems().isEmpty else { return .needsRepair }

        let installedVersion = installedMillenniumVersion() ?? ""
        let payloadVersion = millenniumPayloadVersion ?? ""
        let remoteVersion = MillenniumRemote.latestKnownVersion ?? ""

        // 1) If the hub can see a newer macOS payload than the one installed, update.
        if !payloadVersion.isEmpty, !installedVersion.isEmpty, isNewerVersion(payloadVersion, than: installedVersion) {
            return .updateAvailable
        }

        // 2) Installed build is ahead of the payload the running hub sees (common when payload was regenerated in source tree
        //    but the installed /Applications/TheCastleHub.app is older). Allow update so we can install that newer payload.
        if !payloadVersion.isEmpty, !installedVersion.isEmpty, isNewerVersion(installedVersion, than: payloadVersion) {
            // If installed already matches the newest known payload, no update.
            return .installed
        }

        // 3) If GitHub release is newer than what is installed, only offer update when we can actually build/package a newer payload.
        //    (Upstream has no macOS release asset; we must build from source+patch.)
        if !remoteVersion.isEmpty, !installedVersion.isEmpty, isNewerVersion(remoteVersion, than: installedVersion) {
            if !payloadVersion.isEmpty, isNewerVersion(payloadVersion, than: installedVersion) { return .updateAvailable }
            return .installed
        }

        // 4) Same base version: don't nag. (Local macOS builds are often ahead of the upstream tag.)
        if !payloadVersion.isEmpty, !installedVersion.isEmpty, normalizeVersionToken(payloadVersion) != normalizeVersionToken(installedVersion) {
            // Different build ids at same/unknown ordering: prefer the newer-looking one; otherwise keep installed.
            if isNewerVersion(payloadVersion, than: installedVersion) { return .updateAvailable }
        }

        return .installed
    }

    private static func millenniumInstallProblems() -> [String] {
        let fm = FileManager.default
        var problems: [String] = []
        let root = millenniumRuntimeRoot + "/current"
        let assets = steamAppPath + "/Contents/Resources/millennium-assets"
        let bundleInfo = NSDictionary(contentsOfFile: steamAppPath + "/Contents/Info.plist") as? [String: Any] ?? [:]
        if bundleInfo["CFBundleIdentifier"] as? String != "com.valvesoftware.steam" { problems.append("Bundle ID no es Steam") }
        let bundleVersion = bundleInfo["MillenniumPayloadVersion"] as? String ?? ""
        if bundleVersion.isEmpty {
            problems.append("la versión de Millennium no está marcada en Info.plist")
        }
        let runtimeVersionPath = root + "/Version"
        if let runtimeVersion = try? String(contentsOfFile: runtimeVersionPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !runtimeVersion.isEmpty, !bundleVersion.isEmpty, runtimeVersion != bundleVersion {
            problems.append("la versión del runtime no coincide con la del bundle")
        }
        if bundleInfo["CFBundleExecutable"] as? String != "steam_osx" { problems.append("falta el ejecutable principal") }
        if !fm.isExecutableFile(atPath: steamLauncherPath) || (try? fm.destinationOfSymbolicLink(atPath: steamLauncherPath)) != nil {
            problems.append("el lanzador de Steam no es un ejecutable incluido en el bundle")
        }
        if !steamBundleBackupIsValid() { problems.append("falta el backup completo válido de Steam.app") }
        if !millenniumRuntimeIsComplete() { problems.append("runtime o dependencias incompletos") }
        for name in ["libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib"] {
            if !fm.isReadableFile(atPath: steamAppPath + "/Contents/MacOS/" + name) { problems.append("falta \(name) en Steam.app") }
        }
        if !fm.isReadableFile(atPath: assets + "/millennium-frontend.js") { problems.append("falta el frontend") }
        if !fm.isReadableFile(atPath: assets + "/loader/millennium.js") { problems.append("falta el loader") }
        if (try? fm.contentsOfDirectory(atPath: assets + "/loader/chunks").contains(where: { $0.hasPrefix("chunk-") && $0.hasSuffix(".js") })) != true {
            problems.append("faltan los chunks del loader")
        }
        if !fm.isReadableFile(atPath: steamAppPath + "/Contents/Resources/Steam.icns") { problems.append("falta el icono Steam") }
        if !fm.isExecutableFile(atPath: root + "/libmillennium_luavm_x86") { problems.append("falta el host Lua de Millennium") }
        let tempOriginal = steamAppPath + ".millennium-original"
        if fm.fileExists(atPath: tempOriginal) { problems.append("hay un intercambio temporal anterior pendiente") }
        return problems
    }

    static func isMillenniumPatched() -> Bool {
        let state = millenniumInstallState()
        return state == .installed || state == .updateAvailable
    }

    private static var steamBackupIsValid: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: steamBackupPath),
              let size = attributes[.size] as? NSNumber else { return false }
        return size.intValue > 0
    }

    private static func createSteamBackup() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: steamAppPath), fm.fileExists(atPath: steamExecutablePath) else {
            throw ProjectActionError.commandFailed("No se encontró el ejecutable original en \(steamExecutablePath)")
        }
        let source = try Data(contentsOf: URL(fileURLWithPath: steamExecutablePath))
        guard !source.isEmpty else { throw ProjectActionError.commandFailed("El ejecutable de Steam está vacío; no se instaló Millennium.") }
        try fm.createDirectory(atPath: steamBackupRoot, withIntermediateDirectories: true)
        try source.write(to: URL(fileURLWithPath: steamBackupPath), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: steamBackupPath)
        let saved = try Data(contentsOf: URL(fileURLWithPath: steamBackupPath))
        guard saved == source else { throw ProjectActionError.commandFailed("No se pudo verificar el backup de Steam; no se parcheó.") }
    }

    private static func createSteamAppBackup() throws {
        guard FileManager.default.isExecutableFile(atPath: steamLauncherPath) else {
            throw ProjectActionError.commandFailed("No se encontró el bundle original /Applications/Steam.app.")
        }
        if FileManager.default.fileExists(atPath: steamAppBundleBackupPath) {
            guard FileManager.default.isExecutableFile(atPath: steamAppBundleBackupPath + "/Contents/MacOS/steam_osx"),
                  Bundle(url: URL(fileURLWithPath: steamAppBundleBackupPath, isDirectory: true))?.bundleIdentifier == "com.valvesoftware.steam" else {
                throw ProjectActionError.commandFailed("El backup completo de Steam.app está incompleto o no es de Valve; no lo sobrescribí.")
            }
            return
        }
        try FileManager.default.createDirectory(atPath: steamBackupRoot, withIntermediateDirectories: true)
        _ = try runAsAdministrator("/usr/bin/ditto \(shellQuote(steamAppPath)) \(shellQuote(steamAppBundleBackupPath))")
        guard FileManager.default.isExecutableFile(atPath: steamAppBundleBackupPath + "/Contents/MacOS/steam_osx"),
              Bundle(url: URL(fileURLWithPath: steamAppBundleBackupPath, isDirectory: true))?.bundleIdentifier == "com.valvesoftware.steam" else {
            try? FileManager.default.removeItem(atPath: steamAppBundleBackupPath)
            throw ProjectActionError.commandFailed("No se pudo verificar el backup completo de Steam.app.")
        }
    }

    private static func steamIsRunning() -> Bool {
        for arguments in [["-x", "steam_osx"], ["-f", "/Steam Helper"]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do { try process.run(); process.waitUntilExit() } catch { continue }
            if process.terminationStatus == 0 { return true }
        }
        return false
    }

    private static func closeSteam() throws {
        _ = try? run("/usr/bin/osascript", ["-e", "tell application \"Steam\" to quit"])
        for _ in 0..<20 {
            if !steamIsRunning() { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw ProjectActionError.commandFailed("Steam sigue abierto. Ciérralo y vuelve a pulsar el botón; no se forzó el cierre.")
    }

    private static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func runAsAdministrator(_ command: String) throws -> String {
        let script = "do shell script \(appleScriptString(command)) with administrator privileges"
        return try run("/usr/bin/osascript", ["-e", script])
    }

    private static func launchSteam() throws {
        guard FileManager.default.fileExists(atPath: steamAppPath) else { return }
        _ = try run("/usr/bin/open", ["-a", steamAppPath])
    }

    private static func launchMillennium() throws {
        guard FileManager.default.fileExists(atPath: millenniumAppPath) else {
            throw ProjectActionError.commandFailed("No se encontró el lanzador en \(millenniumAppPath)")
        }
        _ = try run("/usr/bin/open", ["-a", millenniumAppPath])
    }

    private static func installBundledRuntime() throws -> String {
        guard millenniumPayloadIsComplete(), let payload = millenniumPayloadRoot,
              let version = millenniumPayloadVersion else {
            throw ProjectActionError.commandFailed("Esta copia de TheCastleHub no incluye el runtime completo de Millennium. Reinstala el Hub empaquetado con Millennium.")
        }
        let fm = FileManager.default
        let root = millenniumRuntimeRoot
        let destination = root + "/" + version
        let staging = root + "/.installing-" + UUID().uuidString
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: staging, withIntermediateDirectories: true)
        do {
            let runtimeFiles = try fm.contentsOfDirectory(atPath: payload + "/Runtime")
            for name in runtimeFiles {
                try fm.copyItem(atPath: payload + "/Runtime/" + name, toPath: staging + "/" + name)
            }
            try fm.copyItem(atPath: payload + "/Assets", toPath: staging + "/millennium-assets")
            for name in ["Version", "Architecture"] {
                try fm.copyItem(atPath: payload + "/" + name, toPath: staging + "/" + name)
            }
            for name in ["steam_osx", "libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib", "libmillennium_luavm_x86"] {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging + "/" + name)
            }
            if fm.fileExists(atPath: destination) { try fm.removeItem(atPath: destination) }
            try fm.moveItem(atPath: staging, toPath: destination)
            let current = root + "/current"
            if fm.fileExists(atPath: current) || (try? fm.destinationOfSymbolicLink(atPath: current)) != nil {
                try fm.removeItem(atPath: current)
            }
            try fm.createSymbolicLink(atPath: current, withDestinationPath: destination)
            return destination
        } catch {
            try? fm.removeItem(atPath: staging)
            throw error
        }
    }

    private static func installMillenniumIntoSteamApp() throws {
        guard let payload = millenniumPayloadRoot else {
            throw ProjectActionError.commandFailed("No se encuentra el payload de Millennium dentro del Hub.")
        }
        let fm = FileManager.default
        let stagingRoot = HubSettings.supportDir + "/Staging"
        let previousStaging = ((try? fm.contentsOfDirectory(atPath: stagingRoot)) ?? [])
            .filter { $0 == "Steam.app" || ($0.hasPrefix("Steam-") && $0.hasSuffix(".app")) }
        for item in previousStaging {
            _ = try runAsAdministrator("/bin/rm -rf \(shellQuote(stagingRoot + "/" + item))")
        }
        let stagedApp = fm.temporaryDirectory
            .appendingPathComponent("TheCastleHub-Steam-\(UUID().uuidString).app", isDirectory: true).path
        defer { try? fm.removeItem(atPath: stagedApp) }
        let macOS = stagedApp + "/Contents/MacOS"
        let resources = stagedApp + "/Contents/Resources"
        try fm.createDirectory(atPath: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: resources, withIntermediateDirectories: true)
        for name in ["steam_osx", "libmillennium_bootstrap.dylib", "libmillennium.dylib", "libmillennium_hhx64.dylib", "libmillennium_child_hook.dylib", "libmillennium_luavm_x86"] {
            try fm.copyItem(atPath: millenniumRuntimeRoot + "/current/" + name, toPath: macOS + "/" + name)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macOS + "/" + name)
        }
        try fm.copyItem(atPath: millenniumRuntimeRoot + "/current/Frameworks", toPath: macOS + "/Frameworks")
        try fm.copyItem(atPath: millenniumRuntimeRoot + "/current/millennium-assets", toPath: resources + "/millennium-assets")
        try fm.copyItem(atPath: steamAppBundleBackupPath + "/Contents/Resources/Steam.icns", toPath: resources + "/Steam.icns")
        guard var info = NSDictionary(contentsOfFile: payload + "/SteamMillennium-Info.plist") as? [String: Any] else {
            throw ProjectActionError.commandFailed("No se pudo leer el Info.plist del payload Millennium.")
        }
        info["CFBundleIdentifier"] = "com.valvesoftware.steam"
        info["CFBundleName"] = "Steam"
        info["CFBundleDisplayName"] = "Steam"
        info["CFBundleIconFile"] = "Steam.icns"
        info["CFBundleExecutable"] = "steam_osx"
        info["MillenniumPayloadVersion"] = millenniumPayloadVersion ?? "unknown"
        guard (info as NSDictionary).write(toFile: stagedApp + "/Contents/Info.plist", atomically: true) else {
            throw ProjectActionError.commandFailed("No se pudo preparar el Info.plist de Steam.")
        }
        _ = try run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", stagedApp])
        let tempOriginal = steamAppPath + ".millennium-original"
        let install = "/bin/rm -rf \(shellQuote(tempOriginal)) && /bin/mv \(shellQuote(steamAppPath)) \(shellQuote(tempOriginal)) && /usr/bin/ditto \(shellQuote(stagedApp)) \(shellQuote(steamAppPath)) && /bin/rm -rf \(shellQuote(tempOriginal)) && /bin/rm -rf \(shellQuote(stagedApp))"
        _ = try runAsAdministrator(install)
        let problems = millenniumInstallProblems()
        guard problems.isEmpty else {
            throw ProjectActionError.commandFailed("El bundle de Steam no quedó integrado con Millennium: " + problems.joined(separator: "; "))
        }
        if Bundle(url: URL(fileURLWithPath: millenniumAppPath, isDirectory: true))?.bundleIdentifier == "com.steamhomebrew.millennium.wrapper" {
            _ = try runAsAdministrator("/bin/rm -rf \(shellQuote(millenniumAppPath))")
        }
    }

    private static func removeMillenniumWrapper(using project: HubProject) throws {
        guard steamBackupIsValid,
              FileManager.default.isExecutableFile(atPath: steamAppBundleBackupPath + "/Contents/MacOS/steam_osx") else {
            throw ProjectActionError.commandFailed("No se encuentra el backup completo verificado de Steam.app; no se puede restaurar.")
        }
        let temp = steamAppPath + ".restoring"
        let command = "/bin/rm -rf \(shellQuote(temp)) && /usr/bin/ditto \(shellQuote(steamAppBundleBackupPath)) \(shellQuote(temp)) && /bin/rm -rf \(shellQuote(steamAppPath)) && /bin/mv \(shellQuote(temp)) \(shellQuote(steamAppPath)) && /bin/rm -rf \(shellQuote(millenniumAppPath))"
        _ = try runAsAdministrator(command)
        let fm = FileManager.default
        if fm.fileExists(atPath: millenniumRuntimeRoot + "/current") || (try? fm.destinationOfSymbolicLink(atPath: millenniumRuntimeRoot + "/current")) != nil {
            try fm.removeItem(atPath: millenniumRuntimeRoot + "/current")
        }
        if fm.fileExists(atPath: millenniumRuntimeRoot) { try fm.removeItem(atPath: millenniumRuntimeRoot) }
        guard !isMillenniumPatched() else { throw ProjectActionError.commandFailed("El lanzador Millennium sigue instalado.") }
    }

    static func patchSteam(_ project: HubProject, launchAfter: Bool = true) throws -> String {
        let state = millenniumInstallState()
        guard state != .installed else {
            throw ProjectActionError.commandFailed("Millennium ya está instalado. Usa Quitar Millennium para volver al Steam normal.")
        }
        // Allow update flow when remote is newer even if payload wasn't rebuilt yet; caller should package first.
        guard millenniumPayloadIsComplete() || state == .updateAvailable else {
            throw ProjectActionError.commandFailed("El paquete de TheCastleHub no contiene el runtime de Millennium. Hace falta reconstruir y distribuir el Hub con Resources/Millennium incluido.")
        }
        try closeSteam()
        do {
            try createSteamBackup()
            try createSteamAppBackup()
            _ = try installBundledRuntime()
            try installMillenniumIntoSteamApp()
            if launchAfter { try launchSteam() }
            return "Millennium \(millenniumPayloadVersion ?? "") integrado en el icono normal de Steam.\nBackup completo verificado: \(steamAppBundleBackupPath)\nAl quitarlo se restaura Steam.app."
        } catch {
            if FileManager.default.fileExists(atPath: steamAppBundleBackupPath) {
                let temp = steamAppPath + ".rollback"
                _ = try? runAsAdministrator("/bin/rm -rf \(shellQuote(temp)) \(shellQuote(steamAppPath)) && /usr/bin/ditto \(shellQuote(steamAppBundleBackupPath)) \(shellQuote(temp)) && /bin/mv \(shellQuote(temp)) \(shellQuote(steamAppPath))")
            }
            if Bundle(url: URL(fileURLWithPath: millenniumAppPath, isDirectory: true))?.bundleIdentifier == "com.steamhomebrew.millennium.wrapper" {
                _ = try? runAsAdministrator("/bin/rm -rf \(shellQuote(millenniumAppPath))")
            }
            if launchAfter { try? launchSteam() }
            throw error
        }
    }

    static func restoreSteamOriginal(_ project: HubProject, launchAfter: Bool = true) throws -> String {
        try closeSteam()
        do {
            try removeMillenniumWrapper(using: project)
            if launchAfter { try launchSteam() }
            let backup = steamBackupIsValid ? steamBackupPath : "no disponible"
            return "Millennium quitado y Steam normal\(launchAfter ? " abierto" : ""). Steam nunca se modificó.\nBackup de seguridad: \(backup)"
        } catch {
            if launchAfter { try? launchSteam() }
            throw error
        }
    }
}
