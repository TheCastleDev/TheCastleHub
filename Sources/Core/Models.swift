import Foundation

enum ProjectKind: String, Codable, Hashable {
    case normal
    case steamPatch
}

enum ProjectCategory: String, Codable, CaseIterable, Hashable {
    case gaming = "Gaming"
    case other = "Otros"
}

struct HubProject: Codable, Identifiable, Hashable {
    var id: String { fullName.isEmpty ? name : fullName }
    let name: String
    let fullName: String
    let description: String
    let htmlURL: String
    let homepage: String?
    let language: String
    let topics: [String]
    let updatedAt: Date?
    let isPrivate: Bool
    let stargazersCount: Int

    var localPath: String? = nil
    var applicationPath: String? = nil
    var kind: ProjectKind = .normal
    /// Para proyectos gestionados fuera del flujo GitHub (ej. Millennium)
    var cloneURL: String? = nil
    var managedInstallPath: String? = nil
    var category: ProjectCategory = .gaming

    var displayDescription: String {
        let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? "Proyecto de TheCastleDev" : d
    }

    var shortUpdated: String {
        guard let updatedAt else { return "—" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = Locale(identifier: "es_ES")
        return f.localizedString(for: updatedAt, relativeTo: Date())
    }

    var symbol: String {
        let n = name.lowercased()
        if n.contains("millennium") { return "drop.triangle.fill" }
        if n.contains("hud") { return "gauge.with.dots.needle.67percent" }
        if n.contains("macprot") || n.contains("proton") || n.contains("wine") { return "shippingbox.fill" }
        if n.contains("hub") || n.contains("launcher") { return "square.grid.2x2.fill" }
        if n.contains("engine") { return "cube.transparent.fill" }
        if n.contains("game") { return "gamecontroller.fill" }
        return "sparkles"
    }

    var accentKey: String {
        let n = name.lowercased()
        if n.contains("millennium") { return "millennium" }
        if n.contains("hud") { return "hud" }
        if n.contains("macprot") { return "macprot" }
        if n.contains("hub") { return "hub" }
        return "default"
    }

    var effectiveCloneURL: String {
        if let cloneURL, !cloneURL.isEmpty { return cloneURL }
        return "https://github.com/\(fullName).git"
    }
}

struct HubSettings: Codable {
    var pinned: [String] = []
    var localRoots: [String] = [
        NSHomeDirectory() + "/Documents/Programacion/Generic",
        NSHomeDirectory() + "/Documents/Programacion"
    ]
    var lastRefresh: Date? = nil

    static let supportDir = NSHomeDirectory() + "/Library/Application Support/TheCastleHub"
    static let configPath = supportDir + "/config.json"
    static let cachePath = supportDir + "/projects-cache.json"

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
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(self)
        try data.write(to: URL(fileURLWithPath: Self.configPath), options: .atomic)
    }
}
