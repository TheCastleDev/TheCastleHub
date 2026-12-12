import Foundation
import AppKit

enum ProjectInstallState {
    case notInstalled
    case installed
    case updateAvailable
    case working(String)

    var title: String {
        switch self {
        case .notInstalled: return "Instalar"
        case .installed: return "Instalado"
        case .updateAvailable: return "Actualizar"
        case .working(let t): return t
        }
    }

    var systemImage: String {
        switch self {
        case .notInstalled: return "arrow.down.circle.fill"
        case .installed: return "checkmark.circle.fill"
        case .updateAvailable: return "arrow.triangle.2.circlepath.circle.fill"
        case .working: return "hourglass.circle.fill"
        }
    }
}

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
    @Published var workingIDs: Set<String> = []
    @Published var updateAvailable: Set<String> = []

    enum ProjectFilter: String, CaseIterable, Identifiable {
        case all = "Todos"
        case local = "Instalados"
        case remote = "No instalados"
        case pinned = "Fijados"
        var id: String { rawValue }
    }

    init() {
        let cached = GitHubProjects.loadCache()
        let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
        projects = Detector.resolveLocalPaths(for: base, roots: settings.localRoots)
        selectedProjectID = projects.first?.id ?? ""
        status = cached.isEmpty ? "Mostrando proyectos conocidos. Refrescando GitHub (tag gaming)..." : "Cargado desde caché (\(projects.count))."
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
                status = "No hay repos con topic 'gaming' en TheCastleDev. Mostrando proyectos conocidos."
            } else {
                status = "Sincronizado: \(merged.count) proyectos (tag gaming)."
            }
            projects = merged
            GitHubProjects.saveCache(merged)
            settings.lastRefresh = Date()
            persist()
            if selectedProjectID.isEmpty || !projects.contains(where: { $0.id == selectedProjectID }) {
                selectedProjectID = projects.first?.id ?? ""
            }
            await refreshUpdateStates()
        } catch {
            lastError = error.localizedDescription
            let cached = GitHubProjects.loadCache()
            let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
            projects = Detector.resolveLocalPaths(for: base, roots: settings.localRoots)
            status = "Sin conexión/API GitHub. Mostrando caché/local."
            if selectedProjectID.isEmpty { selectedProjectID = projects.first?.id ?? "" }
            await refreshUpdateStates()
        }
    }

    func refreshLocalState() {
        projects = Detector.resolveLocalPaths(for: projects, roots: settings.localRoots)
    }

    func refreshUpdateStates() async {
        let snapshot = projects
        let result = await Task.detached(priority: .utility) { () -> Set<String> in
            var ids = Set<String>()
            for p in snapshot {
                guard p.localPath != nil else { continue }
                // fetch rápido para detectar behind; si no hay red, ignoramos
                if let path = p.localPath {
                    let fetch = Process()
                    fetch.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    fetch.arguments = ["git", "-C", path, "fetch", "--quiet", "--all", "--prune"]
                    let pipe = Pipe(); fetch.standardOutput = pipe; fetch.standardError = pipe
                    try? fetch.run(); fetch.waitUntilExit()
                }
                if ProjectActions.hasUpdate(p) == true { ids.insert(p.id) }
            }
            return ids
        }.value
        updateAvailable = result
    }

    func installState(for project: HubProject) -> ProjectInstallState {
        if workingIDs.contains(project.id) { return .working("Trabajando...") }
        guard project.localPath != nil else { return .notInstalled }
        if updateAvailable.contains(project.id) { return .updateAvailable }
        return .installed
    }

    func primaryAction(for project: HubProject) {
        switch installState(for: project) {
        case .notInstalled: install(project)
        case .updateAvailable: update(project)
        case .installed: remove(project)
        case .working: break
        }
    }

    func install(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        workingIDs.insert(project.id)
        status = "Instalando \(project.name)..."
        lastError = ""
        let settingsCopy = settings
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do { return .success(try ProjectActions.install(project, settings: settingsCopy)) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success:
                status = "\(project.name) instalado."
                refreshLocalState()
                await refreshUpdateStates()
            case .failure(let e):
                lastError = e.localizedDescription
                status = "Error al instalar \(project.name)."
            }
        }
    }

    func update(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        workingIDs.insert(project.id)
        status = "Actualizando \(project.name)..."
        lastError = ""
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do { return .success(try ProjectActions.update(project)) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success(let out):
                updateAvailable.remove(project.id)
                status = "\(project.name) actualizado. \(out.trimmingCharacters(in: .whitespacesAndNewlines))"
                refreshLocalState()
                await refreshUpdateStates()
            case .failure(let e):
                lastError = e.localizedDescription
                status = "Error al actualizar \(project.name)."
            }
        }
    }

    func remove(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        let confirm = NSAlert()
        confirm.messageText = "Quitar \(project.name)"
        confirm.informativeText = "Se moverá a la papelera la copia local:\n\(project.localPath ?? "-")\n\nNo se borra el repo de GitHub."
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Quitar")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        workingIDs.insert(project.id)
        status = "Quitando \(project.name)..."
        let settingsCopy = settings
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
                do { try ProjectActions.removeLocal(project, settings: settingsCopy); return .success(()) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success:
                updateAvailable.remove(project.id)
                status = "\(project.name) quitado (papelera)."
                refreshLocalState()
            case .failure(let e):
                lastError = e.localizedDescription
                status = "Error al quitar \(project.name)."
            }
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
