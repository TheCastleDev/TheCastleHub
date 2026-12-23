import Foundation
import AppKit

struct HubReleaseAsset: Decodable {
    let name: String
    let browser_download_url: String
}

struct HubRelease: Decodable {
    let tag_name: String
    let name: String?
    let html_url: String
    let body: String?
    let draft: Bool
    let prerelease: Bool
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
    static var apiBase: String = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_API_BASE"] ?? "https://api.github.com"
    static var releasesAPI: String { "\(apiBase)/repos/\(repo)/releases/latest" }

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
        guard let url = URL(string: releasesAPI) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 404 {
                if let fallback = try await fetchLatestReleaseFromList() { return fallback }
                throw NSError(domain: "HubUpdater", code: 404, userInfo: [NSLocalizedDescriptionKey: "No hay ninguna release publicada en GitHub para TheCastleHub todavía. Publica un tag v* para crearla."])
            }
            if http.statusCode >= 400 {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw NSError(domain: "GitHub", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "GitHub API \(http.statusCode): \(body)"])
            }
        }
        return try JSONDecoder().decode(HubRelease.self, from: data)
    }

    private static func fetchLatestReleaseFromList() async throws -> HubRelease? {
        guard let url = URL(string: "\(apiBase)/repos/\(repo)/releases?per_page=10") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { return nil }
        let releases = try JSONDecoder().decode([HubRelease].self, from: data)
        return releases.first(where: { !$0.draft && !$0.prerelease }) ?? releases.first(where: { !$0.draft })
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
        do {
            log("1) Comprobando release real en GitHub...")
            let release = try await fetchLatestRelease()
            log("   OK: release \(release.tag_name) visible. asset=\(preferredDMGAsset(for: release)?.name ?? "ninguno")")
            guard let asset = preferredDMGAsset(for: release), let assetURL = URL(string: asset.browser_download_url) else {
                return (false, lines.joined(separator: "\n") + "\nERROR: la release no tiene DMG instalable.")
            }

            log("2) Levantando API local de prueba (misma estructura que GitHub, update forzada)...")
            let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TheCastleHub-update-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let dmgURL = work.appendingPathComponent(asset.name)
            let (tmp, resp) = try await URLSession.shared.download(from: assetURL)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                return (false, lines.joined(separator: "\n") + "\nERROR: no se pudo descargar el DMG real (HTTP \(http.statusCode)).")
            }
            try FileManager.default.moveItem(at: tmp, to: dmgURL)

            let payload: [String: Any] = [
                "tag_name": release.tag_name,
                "name": release.name ?? release.tag_name,
                "html_url": release.html_url,
                "body": "Test de actualización local",
                "draft": false,
                "prerelease": false,
                "assets": [[
                    "name": asset.name,
                    "browser_download_url": dmgURL.absoluteString
                ]]
            ]
            let json = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
            let latestPath = work.appendingPathComponent("latest.json")
            try json.write(to: latestPath)

            let py = """
import json, http.server, socketserver, os, sys
base = sys.argv[1]
port = int(sys.argv[2])
latest = open(os.path.join(base,'latest.json'),'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.endswith('/releases/latest'):
            self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(latest)
        elif self.path.endswith('/releases?per_page=10'):
            self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(b'['+latest+b']')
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
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            proc.arguments = [pyPath.path, work.path, String(port)]
            try proc.run()
            defer { proc.terminate() }
            try await Task.sleep(nanoseconds: 400_000_000)

            let oldBase = apiBase
            let oldForce = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_FORCE_INSTALL"]
            let oldDest = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_DEST"]
            let oldNoRelaunch = ProcessInfo.processInfo.environment["THECASTLEHUB_UPDATE_NO_RELAUNCH"]
            apiBase = "http://127.0.0.1:\(port)"
            setenv("THECASTLEHUB_UPDATE_FORCE_INSTALL", "1", 1)
            let dest = work.appendingPathComponent("TheCastleHub.app").path
            setenv("THECASTLEHUB_UPDATE_DEST", dest, 1)
            setenv("THECASTLEHUB_UPDATE_NO_RELAUNCH", "1", 1)
            defer {
                apiBase = oldBase
                if let oldForce { setenv("THECASTLEHUB_UPDATE_FORCE_INSTALL", oldForce, 1) } else { unsetenv("THECASTLEHUB_UPDATE_FORCE_INSTALL") }
                if let oldDest { setenv("THECASTLEHUB_UPDATE_DEST", oldDest, 1) } else { unsetenv("THECASTLEHUB_UPDATE_DEST") }
                if let oldNoRelaunch { setenv("THECASTLEHUB_UPDATE_NO_RELAUNCH", oldNoRelaunch, 1) } else { unsetenv("THECASTLEHUB_UPDATE_NO_RELAUNCH") }
            }

            log("3) Consultando API local...")
            let mock = try await fetchLatestRelease()
            log("   OK: API local responde tag=\(mock.tag_name)")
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
            throw NSError(domain: "HubUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "La release \(release.tag_name) no tiene un DMG descargable. Sube un asset .dmg a la release de GitHub."])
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
