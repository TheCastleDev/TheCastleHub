import Foundation

struct GameProfile: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var executable: String
    var prefixPath: String
    var runtimePath: String = ""      // ruta al runtime MacProt (root)
    var arguments: String = ""
    var envExtra: String = ""          // "KEY=VAL KEY2=VAL2"
    var enableHidraw: Bool = true
    var dxvkHud: String = ""           // ej fps,frametimes
    var metalHud: Bool = false         // MTL_HUD_ENABLED=1
    var useTheCastleHUD: Bool = false
    var createdAt: Date = Date()
}

struct MacProtRuntime: Codable, Identifiable, Hashable {
    let name: String
    let path: String
    let winePath: String
    var id: String { path }
}

struct HudInstall: Codable, Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

struct HubSettings: Codable {
    var games: [GameProfile] = []
    var defaultRuntimePath: String = ""
    var theCastleHUDPath: String = ""
    var nvkIcdPath: String = "/Library/GPUBundles/nvmtl/nvk_icd.json"
    var lastSelectedGameID: String = ""

    static let supportDir = NSHomeDirectory() + "/Library/Application Support/TheCastlesGamingHub"
    static let configPath = supportDir + "/config.json"

    static func load() -> HubSettings {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let s = try? JSONDecoder().decode(HubSettings.self, from: data) else {
            return HubSettings()
        }
        return s
    }

    func save() throws {
        try FileManager.default.createDirectory(atPath: Self.supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(self)
        try data.write(to: URL(fileURLWithPath: Self.configPath), options: .atomic)
    }
}
