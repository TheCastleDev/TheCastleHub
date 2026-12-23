import Foundation
import AppKit
import CryptoKit

struct HubReleaseAsset: Decodable {
    let name: String
    let browser_download_url: String
    let sha256: String?
    let size: Int64?
}

struct HubRelease: Decodable {
    let tag_name: String
    let name: String?
    let html_url: String
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let sha256: String?
    let assets: [HubReleaseAsset]
}

enum HubUpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case available(tag: String, url: String, assetURL: String, notes: String)
    case downloading(progress: String)
    case installing
    case failed(String)
}

enum HubUpdater {
    static let repo = "TheCastleDev/TheCastleHub"
    /// URL fija de la última release (redirecciona al asset, sin usar api.github.com).
    static let releasesLatestBase = "https://github.com/\(repo)/releases/latest/download"
    /// Manifiesto publicado por el workflow como asset `version.json` en cada release.
    /// Se puede apuntar a Cloudflare Pages/Netlify con THECASTLEHUB_UPDATE_MANIFEST_URL o Info.plist.
    static var manifestURL: String = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_MANIFEST_URL"]
        ?? (Bundle.main.object(forInfoDictionaryKey: "TheCastleHubUpdateManifestURL") as? String)
        ?? "\(releasesLatestBase)/version.json"

    static func currentVersionString() -> String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "TheCastleHubBuild") as? String ?? ""
        if build.isEmpty { return short }
        return "\(short) (\(build))"
    }

    static func currentTag() -> String {
        // In tagged release builds, TheCastleHubBuild can be set to tag/commit; prefer explicit tag env-style marker if present.
        if let tag = Bundle.main.object(forInfoDictionaryKey: "TheCastleHubReleaseTag") as? String,
           !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tag.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return short.isEmpty ? "" : "v\(short)"
    }

    static func fetchLatestRelease() async throws -> HubRelease {
        var urlString = manifestURL
        // Evita caché de CDN en github.com (los assets de release pueden cachearse unos minutos).
        if let url = URL(string: urlString), url.host?.lowercased() == "github.com", url.query == nil {
            urlString += "?t=\(Int(Date().timeIntervalSince1970))"
        }
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let body = String(data: data, encoding: .utf8) ?? ""
            let hint: String
            if http.statusCode == 404 {
                hint = "No se encontró version.json en \(manifestURL). Publica un tag v* para que el workflow genere y adjunte version.json y el DMG a la release."
            } else {
                hint = "No se pudo leer el manifiesto de actualizaciones (HTTP \(http.statusCode)) en \(manifestURL)."
            }
            let detail = body.isEmpty ? "" : " Respuesta: \(body.prefix(180))"
            throw NSError(domain: "HubUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: hint + detail])
        }
        do {
            return try JSONDecoder().decode(HubRelease.self, from: data)
        } catch {
            throw NSError(domain: "HubUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "El manifiesto de actualizaciones tiene un formato inválido en \(manifestURL): \(error.localizedDescription)"])
        }
    }

    static func isNewerRelease(_ release: HubRelease) -> Bool {
        if ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_FORCE_INSTALL"] == "1" {
            return true
        }
        let latest = normalizeVersion(release.tag_name)
        guard !latest.isEmpty else { return false }
        let current = normalizeVersion(currentComparableVersion())
        if current.isEmpty { return true }
        return compareVersions(latest, current) == .orderedDescending
    }

    private static func currentComparableVersion() -> String {
        // Prefer explicit release tag embedded in app.
        if let tag = Bundle.main.object(forInfoDictionaryKey: "TheCastleHubReleaseTag") as? String,
           !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tag
        }
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return short
    }

    static func testUpdateFlow() async -> (ok: Bool, log: String) {
        var lines: [String] = []
        func log(_ s: String) { lines.append(s) }
        let realManifest = manifestURL
        do {
            log("1) Comprobando version.json de la última release (URL fija, sin API)...")
            log("   URL: \(realManifest)")
            let release: HubRelease
            do {
                release = try await fetchLatestRelease()
                log("   OK: manifiesto leído. tag=\(release.tag_name) asset=\(preferredDMGAsset(for: release)?.name ?? "ninguno")")
            } catch {
                log("   AVISO: no se pudo leer el manifiesto real: \(error.localizedDescription)")
                log("   Se continúa con test local del instalador (no prueba publicación remota).")
                // fallback: usar el DMG local si existe
                let localDMG = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/TheCastleHub-0.1.dmg")
                guard FileManager.default.fileExists(atPath: localDMG.path) else {
                    return (false, lines.joined(separator: "\n") + "\nERROR: tampoco hay DMG local en build/TheCastleHub-0.1.dmg para probar el instalador.")
                }
                let fallback = HubRelease(tag_name: "v0.0-test", name: "test", html_url: realManifest, body: "test local", draft: false, prerelease: false, sha256: nil, assets: [HubReleaseAsset(name: localDMG.lastPathComponent, browser_download_url: localDMG.absoluteString, sha256: nil, size: nil)])
                return try await testInstallFlow(with: fallback, logLines: lines)
            }
            guard preferredDMGAsset(for: release) != nil else {
                return (false, lines.joined(separator: "\n") + "\nERROR: el manifiesto no tiene DMG instalable.")
            }

            return try await testInstallFlow(with: release, logLines: lines)
        } catch {
            log("ERROR: \(error.localizedDescription)")
            return (false, lines.joined(separator: "\n"))
        }
    }

    private static func testInstallFlow(with release: HubRelease, logLines: [String]) async throws -> (ok: Bool, log: String) {
        var lines = logLines
        func log(_ s: String) { lines.append(s) }
        do {
            guard let asset = preferredDMGAsset(for: release), let assetURL = URL(string: asset.browser_download_url) else {
                return (false, lines.joined(separator: "\n") + "\nERROR: no hay DMG instalable.")
            }

            log("2) Levantando manifiesto local de prueba (misma estructura, update forzada)...")
            let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TheCastleHub-update-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let dmgURL = work.appendingPathComponent(asset.name)
            let (tmp, resp) = try await URLSession.shared.download(from: assetURL)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                return (false, lines.joined(separator: "\n") + "\nERROR: no se pudo descargar el DMG real (HTTP \(http.statusCode)).")
            }
            try FileManager.default.moveItem(at: tmp, to: dmgURL)

            let dmgHash = try sha256OfFile(dmgURL)
            // Conservar el SHA publicado (si existe) para que el test verifique también
            // la comprobación real de integridad, en vez de recomputarlo y saltársela.
            let manifestHash = (asset.sha256 ?? release.sha256)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expectedHash = manifestHash?.isEmpty == false ? manifestHash! : dmgHash
            let payload: [String: Any] = [
                "tag_name": release.tag_name,
                "name": release.name ?? release.tag_name,
                "html_url": release.html_url,
                "body": "Test de actualización local",
                "draft": false,
                "prerelease": false,
                "sha256": expectedHash,
                "assets": [[
                    "name": asset.name,
                    "browser_download_url": dmgURL.absoluteString,
                    "sha256": expectedHash
                ]]
            ]
            let json = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
            let latestPath = work.appendingPathComponent("update.json")
            try json.write(to: latestPath)

            let py = """
import json, http.server, socketserver, os, sys
base = sys.argv[1]
port = int(sys.argv[2])
latest = open(os.path.join(base,'update.json'),'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split('?', 1)[0]
        if path.endswith('/update.json') or path.endswith('/version.json') or path == '/':
            self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(latest)
        else:
            self.send_response(404); self.end_headers()
    def log_message(self, fmt, *args): pass
class S(socketserver.TCPServer):
    allow_reuse_address = True
S(('127.0.0.1', port), H).serve_forever()
"""
            let pyPath = work.appendingPathComponent("srv.py")
            try py.write(to: pyPath, atomically: true, encoding: .utf8)
            let port = Int.random(in: 18100...18999)
            // /usr/bin/python3 en macOS es un shim que invoca xcodebuild -find python3
            // y puede tardar >1 s en arrancar; preferir un binario real si existe.
            let pythonPath = ["/usr/local/bin/python3", "/opt/homebrew/bin/python3", "/usr/bin/python3"]
                .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: pythonPath)
            proc.arguments = [pyPath.path, work.path, String(port)]
            try proc.run()
            defer { if proc.isRunning { proc.terminate() } }

            let probeConfig = URLSessionConfiguration.ephemeral
            probeConfig.timeoutIntervalForRequest = 0.4
            probeConfig.timeoutIntervalForResource = 0.4
            let probe = URLSession(configuration: probeConfig)
            defer { probe.invalidateAndCancel() }
            let probeURL = URL(string: "http://127.0.0.1:\(port)/version.json")!
            var serverReady = false
            for _ in 0..<20 {
                do {
                    let (_, response) = try await probe.data(from: probeURL)
                    if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                        serverReady = true
                        break
                    }
                } catch {
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            guard serverReady else {
                return (false, lines.joined(separator: "\n") + "\nERROR: el servidor local de prueba no respondió a tiempo (\(pythonPath)).")
            }

            let oldManifest = manifestURL
            let oldForce = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_FORCE_INSTALL"]
            let oldDest = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_DEST"]
            let oldNoRelaunch = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_NO_RELAUNCH"]
            manifestURL = "http://127.0.0.1:\(port)/update.json"
            setenv("THECASTLEHUB_UPDATE_FORCE_INSTALL", "1", 1)
            let dest = work.appendingPathComponent("TheCastleHub.app").path
            setenv("THECASTLEHUB_UPDATE_DEST", dest, 1)
            setenv("THECASTLEHUB_UPDATE_NO_RELAUNCH", "1", 1)
            defer {
                manifestURL = oldManifest
                if let oldForce { setenv("THECASTLEHUB_UPDATE_FORCE_INSTALL", oldForce, 1) } else { unsetenv("THECASTLEHUB_UPDATE_FORCE_INSTALL") }
                if let oldDest { setenv("THECASTLEHUB_UPDATE_DEST", oldDest, 1) } else { unsetenv("THECASTLEHUB_UPDATE_DEST") }
                if let oldNoRelaunch { setenv("THECASTLEHUB_UPDATE_NO_RELAUNCH", oldNoRelaunch, 1) } else { unsetenv("THECASTLEHUB_UPDATE_NO_RELAUNCH") }
            }

            log("3) Consultando manifiesto local...")
            let mock = try await fetchLatestRelease()
            log("   OK: manifiesto local responde tag=\(mock.tag_name)")
            guard isNewerRelease(mock) else {
                return (false, lines.joined(separator: "\n") + "\nERROR: la release mock no se consideró actualizable.")
            }
            log("4) Instalando update de prueba en destino temporal...")
            let installed = try await downloadAndInstall(release: mock)
            let ok = FileManager.default.fileExists(atPath: installed + "/Contents/MacOS/TheCastleHub")
            log(ok ? "   OK: app instalada en \(installed)" : "   ERROR: no apareció el binario instalado")
            return (ok, lines.joined(separator: "\n") + (ok ? "\nRESULTADO: actualización verificada (reinstalación forzada)." : "\nRESULTADO: fallo."))
        } catch {
            log("ERROR: \(error.localizedDescription)")
            return (false, lines.joined(separator: "\n"))
        }
    }

    private static func normalizeVersion(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        // keep only leading numeric/dot/- suffix useful for compare
        return v
    }

    private static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let l = versionComponents(lhs)
        let r = versionComponents(rhs)
        let count = max(l.count, r.count)
        for i in 0..<count {
            let lv = i < l.count ? l[i] : 0
            let rv = i < r.count ? r[i] : 0
            if lv < rv { return .orderedAscending }
            if lv > rv { return .orderedDescending }
        }
        // If numeric parts equal, non-pre-release wins over pre-release.
        let lp = isPrerelease(lhs)
        let rp = isPrerelease(rhs)
        if lp != rp { return lp ? .orderedAscending : .orderedDescending }
        return .orderedSame
    }

    private static func isPrerelease(_ value: String) -> Bool {
        let v = value.lowercased()
        return v.contains("-beta") || v.contains("-alpha") || v.contains("-rc") || v.contains("-dirty")
    }

    private static func versionComponents(_ value: String) -> [Int] {
        let core = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? value
        return core.split(separator: ".").map { part in
            let digits = part.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }

    static func preferredDMGAsset(for release: HubRelease) -> HubReleaseAsset? {
        // Releases de TheCastleHub publican un DMG (nombre esperado: TheCastleHub-<tag>.dmg).
        if let exact = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") && $0.name.lowercased().contains("thecastlehub") }) {
            return exact
        }
        return release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
    }

    static func preferredAssetURL(for release: HubRelease) -> String? {
        preferredDMGAsset(for: release)?.browser_download_url
    }

    static func downloadAndInstall(release: HubRelease) async throws -> String {
        guard let asset = preferredDMGAsset(for: release), let assetURL = URL(string: asset.browser_download_url) else {
            throw NSError(domain: "HubUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "La release \(release.tag_name) no tiene un DMG descargable. Publica un tag v* para que el workflow genere version.json y el DMG."])
        }

        let fm = FileManager.default
        let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TheCastleHub-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let dmgURL = work.appendingPathComponent("TheCastleHub.dmg")
        if assetURL.isFileURL {
            try fm.copyItem(at: assetURL, to: dmgURL)
        } else {
            let (tmp, resp) = try await URLSession.shared.download(from: assetURL)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                throw NSError(domain: "HubUpdater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "No se pudo descargar la actualización (HTTP \(http.statusCode))."])
            }
            try fm.moveItem(at: tmp, to: dmgURL)
        }

        if let expected = asset.sha256 ?? release.sha256, !expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let actual = try sha256OfFile(dmgURL)
            guard actual.lowercased() == expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
                throw NSError(domain: "HubUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "El SHA-256 del DMG no coincide con version.json (esperado \(expected.prefix(16))…, obtenido \(actual.prefix(16))…). Instalación cancelada."])
            }
        }

        let mountPoint = work.appendingPathComponent("mnt", isDirectory: true).path
        try fm.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        _ = try run("/usr/bin/hdiutil", ["attach", dmgURL.path, "-nobrowse", "-readonly", "-mountpoint", mountPoint])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint, "-force"]) }

        let mountedApp = mountPoint + "/TheCastleHub.app"
        guard fm.fileExists(atPath: mountedApp) else {
            throw NSError(domain: "HubUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "El DMG no contiene TheCastleHub.app."])
        }

        let dest = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_DEST"] ?? "/Applications/TheCastleHub.app"
        let staged = work.appendingPathComponent("TheCastleHub.app", isDirectory: true).path
        try fm.copyItem(atPath: mountedApp, toPath: staged)
        do {
            _ = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged])
        } catch {
            let msg = error.localizedDescription.lowercased()
            if msg.contains("not signed at all") || msg.contains("code object is not signed") {
                // Builds locales/no firmadas: no bloquear la actualización.
            } else {
                throw error
            }
        }

        if dest.hasPrefix("/Applications/") {
            let script = "rm -rf \(shellQuote(dest)) && ditto \(shellQuote(staged)) \(shellQuote(dest)) && xattr -cr \(shellQuote(dest)) && touch \(shellQuote(dest))"
            _ = try run("/usr/bin/osascript", ["-e", "do shell script \(appleScriptString(script)) with administrator privileges"])
        } else {
            if fm.fileExists(atPath: dest) { try fm.removeItem(atPath: dest) }
            try fm.copyItem(atPath: staged, toPath: dest)
        }

        return dest
    }

    static func relaunchInstalledApp() {
        let appPath = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_DEST"] ?? "/Applications/TheCastleHub.app"
        if ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_NO_RELAUNCH"] == "1" {
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", appPath]
        try? proc.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NSApp.terminate(nil)
        }
    }

    private static func sha256OfFile(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            guard let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptString(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    private static func run(_ launchPath: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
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
            throw NSError(domain: "HubUpdater", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "Comando falló (\(p.terminationStatus))" : text])
        }
        return text
    }
}
