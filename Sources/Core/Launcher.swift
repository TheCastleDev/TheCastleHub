import Foundation

struct LaunchResult {
    let command: [String]
    let environment: [String: String]
    let pid: Int32?
}

enum Launcher {
    static func buildCommand(game: GameProfile, settings: HubSettings) -> (cmd: [String], env: [String: String]) {
        var env: [String: String] = [:]
        let icd = settings.nvkIcdPath
        if FileManager.default.fileExists(atPath: icd) {
            env["VK_ICD_FILENAMES"] = icd
            env["VK_DRIVER_FILES"] = icd
        }
        env["WINEPREFIX"] = game.prefixPath
        env["WINEDATADIR"] = (game.runtimePath as NSString).appendingPathComponent("share/wine")
        env["WINESERVER"] = (game.runtimePath as NSString).appendingPathComponent("bin/wineserver")
        env["WINEDEBUG"] = env["WINEDEBUG"] ?? "-all"
        env["PROTON_ENABLE_HIDRAW"] = game.enableHidraw ? "1" : "0"
        if !game.dxvkHud.trimmingCharacters(in: .whitespaces).isEmpty {
            env["DXVK_HUD"] = game.dxvkHud
        }
        env["DXVK_LOG_LEVEL"] = env["DXVK_LOG_LEVEL"] ?? "none"
        if game.metalHud { env["MTL_HUD_ENABLED"] = "1" }

        // TheCastleHUD hook (convención): si hay binario, se lanza junto o se pasa env.
        if game.useTheCastleHUD, !settings.theCastleHUDPath.isEmpty {
            env["THECASTLE_HUD"] = "1"
            env["THECASTLE_HUD_PATH"] = settings.theCastleHUDPath
        }

        // env extra "KEY=VAL KEY2=VAL2"
        for token in game.envExtra.split(separator: " ") {
            let part = String(token)
            guard let eq = part.firstIndex(of: "=") else { continue }
            let k = String(part[..<eq])
            let v = String(part[part.index(after: eq)...])
            if !k.isEmpty { env[k] = v }
        }

        let wine = (game.runtimePath as NSString).appendingPathComponent("bin/wine64")
        let wineBin = FileManager.default.isExecutableFile(atPath: wine) ? wine : (game.runtimePath as NSString).appendingPathComponent("bin/wine")
        var cmd = [wineBin, game.executable]
        if !game.arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // split simple (el usuario puede ajustar en config); suficiente para v0.1
            cmd += game.arguments.split(separator: " ").map(String.init)
        }
        return (cmd, env)
    }

    static func launch(game: GameProfile, settings: HubSettings) throws -> LaunchResult {
        let built = buildCommand(game: game, settings: settings)
        guard FileManager.default.isExecutableFile(atPath: built.cmd.first ?? "") else {
            throw NSError(domain: "TheCastlesGamingHub", code: 1, userInfo: [NSLocalizedDescriptionKey: "No se encontró wine en el runtime: \(game.runtimePath)"])
        }
        guard FileManager.default.fileExists(atPath: game.executable) else {
            throw NSError(domain: "TheCastlesGamingHub", code: 2, userInfo: [NSLocalizedDescriptionKey: "No existe el ejecutable: \(game.executable)"])
        }
        try FileManager.default.createDirectory(atPath: game.prefixPath, withIntermediateDirectories: true)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: built.cmd[0])
        p.arguments = Array(built.cmd.dropFirst())
        var merged = ProcessInfo.processInfo.environment
        for (k,v) in built.env { merged[k] = v }
        p.environment = merged
        let logURL = URL(fileURLWithPath: HubSettings.supportDir + "/last-launch.log")
        try? FileManager.default.createDirectory(atPath: HubSettings.supportDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let fh = try? FileHandle(forWritingTo: logURL)
        p.standardOutput = fh
        p.standardError = fh
        try p.run()
        return LaunchResult(command: built.cmd, environment: built.env, pid: p.processIdentifier)
    }
}
