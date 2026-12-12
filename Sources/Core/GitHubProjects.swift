import Foundation

enum GitHubProjects {
    struct APIRepo: Decodable {
        let name: String
        let full_name: String
        let description: String?
        let html_url: String
        let homepage: String?
        let language: String?
        let topics: [String]?
        let updated_at: String?
        let `private`: Bool
        let stargazers_count: Int?
    }

    struct SearchResponse: Decodable {
        let items: [APIRepo]
    }

    static func fetchGamingProjects(user: String = "TheCastleDev") async throws -> [HubProject] {
        // Búsqueda por topic gaming del usuario.
        let q = "user:\(user)+topic:gaming"
        let urlStr = "https://api.github.com/search/repositories?q=\(q)&per_page=50&sort=updated"
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TheCastleHub/0.1", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "GitHub", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "GitHub API \(http.statusCode): \(body)"])
        }
        let dec = JSONDecoder()
        let sr = try dec.decode(SearchResponse.self, from: data)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso2 = ISO8601DateFormatter()
        iso2.formatOptions = [.withInternetDateTime]
        return sr.items.map { r in
            let date = r.updated_at.flatMap { iso.date(from: $0) ?? iso2.date(from: $0) }
            return HubProject(
                name: r.name,
                fullName: r.full_name,
                description: r.description ?? "",
                htmlURL: r.html_url,
                homepage: (r.homepage?.isEmpty == false ? r.homepage : nil),
                language: r.language ?? "",
                topics: r.topics ?? [],
                updatedAt: date,
                isPrivate: r.private,
                stargazersCount: r.stargazers_count ?? 0,
                category: .gaming
            )
        }.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    static func loadCache() -> [HubProject] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: HubSettings.cachePath)) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([HubProject].self, from: data)) ?? []
    }

    static func saveCache(_ projects: [HubProject]) {
        try? FileManager.default.createDirectory(atPath: HubSettings.supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(projects) {
            try? data.write(to: URL(fileURLWithPath: HubSettings.cachePath), options: .atomic)
        }
    }

    static func resolveLocalPath(for project: HubProject, roots: [String]) -> String? {
        let fm = FileManager.default
        for root in roots {
            let candidate = (root as NSString).appendingPathComponent(project.name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
        }
        // también nombres comunes locales
        let alt = NSHomeDirectory() + "/Documents/Programacion/Generic/" + project.name
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: alt, isDirectory: &isDir), isDir.boolValue { return alt }
        return nil
    }
}
