import Foundation
import AppKit

@MainActor
final class HubModel: ObservableObject {
    @Published var settings: HubSettings = .load()
    @Published var projects: [HubProject] = []
    @Published var selectedProjectID: String = ""
    @Published var search: String = ""
    @Published var filter: ProjectFilter = .all
    @Published var status: String = ""
    @Published var loading: Bool = false
    @Published var lastError: String = ""

    enum ProjectFilter: String, CaseIterable, Identifiable {
        case all = "Todos"
        case local = "Locales"
        case remote = "Solo GitHub"
        case pinned = "Fijados"
        var id: String { rawValue }
    }

    init() {
        let cached = GitHubProjects.loadCache()
        let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
        projects = Detector.resolveLocalPaths(for: base, roots: settings.localRoots)
        selectedProjectID = projects.first?.id ?? ""
        status = cached.isEmpty ? "Mostrando proyectos conocidos. Pulsa Refrescar para leer GitHub (tag gaming)." : "Cargado desde caché (\(projects.count))."
        Task { await refresh() }
    }

    var filteredProjects: [HubProject] {
        var list = projects
        switch filter {
        case .all: break
        case .local: list = list.filter { $0.localPath != nil }
        case .remote: list = list.filter { $0.localPath == nil }
        case .pinned: list = list.filter { settings.pinned.contains($0.id) }
        }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(q) ||
                $0.description.lowercased().contains(q) ||
                $0.topics.joined(separator: " ").lowercased().contains(q)
            }
        }
        return list
    }

    var featured: [HubProject] {
        let pinned = projects.filter { settings.pinned.contains($0.id) }
        if !pinned.isEmpty { return Array(pinned.prefix(4)) }
        return Array(projects.prefix(4))
    }

    var selectedProject: HubProject? { projects.first { $0.id == selectedProjectID } }

    func refresh() async {
        loading = true
        lastError = ""
        defer { loading = false }
        do {
            let fetched = try await GitHubProjects.fetchGamingProjects(user: "TheCastleDev")
            var merged = Detector.resolveLocalPaths(for: fetched, roots: settings.localRoots)
            if merged.isEmpty {
                merged = Detector.resolveLocalPaths(for: Detector.knownLocalProjects(roots: settings.localRoots), roots: settings.localRoots)
                status = "No hay repos públicos con topic 'gaming' en TheCastleDev. Mostrando proyectos conocidos."
            } else {
                status = "Sincronizado con GitHub: \(merged.count) proyectos con tag gaming."
            }
            projects = merged
            GitHubProjects.saveCache(merged)
            settings.lastRefresh = Date()
            persist()
            if selectedProjectID.isEmpty || !projects.contains(where: { $0.id == selectedProjectID }) {
                selectedProjectID = projects.first?.id ?? ""
            }
        } catch {
            lastError = error.localizedDescription
            // fallback a caché/conocidos
            let cached = GitHubProjects.loadCache()
            let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
            projects = Detector.resolveLocalPaths(for: base, roots: settings.localRoots)
            status = "Sin conexión/API GitHub. Mostrando caché/local."
            if selectedProjectID.isEmpty { selectedProjectID = projects.first?.id ?? "" }
        }
    }

    func persist() {
        do { try settings.save() } catch { lastError = "No se pudo guardar config: \(error.localizedDescription)" }
    }

    func togglePin(_ project: HubProject) {
        if let i = settings.pinned.firstIndex(of: project.id) { settings.pinned.remove(at: i) }
        else { settings.pinned.append(project.id) }
        persist()
    }

    func isPinned(_ project: HubProject) -> Bool { settings.pinned.contains(project.id) }

    func openGitHub(_ project: HubProject) { ProjectActions.openURL(project.htmlURL) }
    func openLocal(_ project: HubProject) { if let p = project.localPath { ProjectActions.openPath(p) } }
    func openTerminal(_ project: HubProject) { if let p = project.localPath { ProjectActions.openTerminal(at: p) } }
    func copyClone(_ project: HubProject) {
        ProjectActions.copyToClipboard("git clone " + ProjectActions.gitCloneURL(for: project))
        status = "Comando git clone copiado para \(project.name)."
    }

    func revealConfig() {
        NSWorkspace.shared.selectFile(HubSettings.configPath, inFileViewerRootedAtPath: HubSettings.supportDir)
    }
}
