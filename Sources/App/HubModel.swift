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
        case .installed: return "Quitar"
        case .updateAvailable: return "Actualizar"
        case .working(let t): return t
        }
    }

    var systemImage: String {
        switch self {
        case .notInstalled: return "arrow.down.circle.fill"
        case .installed: return "trash.circle.fill"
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
    @Published var status: String = ""
    @Published var loading: Bool = false
    @Published var lastError: String = ""
    @Published var workingIDs: Set<String> = []
    @Published var updateAvailable: Set<String> = []
    @Published var health: [String: ProjectHealth] = [:]

    init() {
        let cached = GitHubProjects.loadCache()
        let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
        projects = Detector.resolveLocalPaths(for: Detector.merge(primary: base, extra: Detector.extraProjects()), roots: settings.localRoots)
        selectedProjectID = projects.first?.id ?? ""
        status = cached.isEmpty ? "Cargando proyectos (tag gaming)..." : "Cargado desde caché (\(projects.count))."
        recomputeHealth()
        Task { await refresh() }
    }

    @Published var category: ProjectCategory = .gaming

    var filteredProjects: [HubProject] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.filter { p in
            guard p.category == category else { return false }
            guard !q.isEmpty else { return true }
            return p.name.lowercased().contains(q) ||
                p.description.lowercased().contains(q) ||
                p.topics.joined(separator: " ").lowercased().contains(q)
        }
    }

    var selectedProject: HubProject? { projects.first { $0.id == selectedProjectID } }

    func refresh() async {
        loading = true
        lastError = ""
        defer { loading = false }
        do {
            let fetched = try await GitHubProjects.fetchGamingProjects(user: "TheCastleDev")
            var merged = fetched
            if merged.isEmpty {
                merged = Detector.knownLocalProjects(roots: settings.localRoots)
                status = "No hay repos con topic 'gaming'. Mostrando conocidos."
            } else {
                status = "Sincronizado: \(merged.count) proyectos (tag gaming) + extras."
            }
            let all = Detector.resolveLocalPaths(for: Detector.merge(primary: merged, extra: Detector.extraProjects()), roots: settings.localRoots)
            projects = all
            GitHubProjects.saveCache(merged) // solo GitHub; extras son locales
            settings.lastRefresh = Date()
            persist()
            if selectedProjectID.isEmpty || !projects.contains(where: { $0.id == selectedProjectID }) {
                selectedProjectID = projects.first?.id ?? ""
            }
            await refreshUpdateStates()
            recomputeHealth()
        } catch {
            lastError = error.localizedDescription
            let cached = GitHubProjects.loadCache()
            let base = cached.isEmpty ? Detector.knownLocalProjects(roots: settings.localRoots) : cached
            projects = Detector.resolveLocalPaths(for: Detector.merge(primary: base, extra: Detector.extraProjects()), roots: settings.localRoots)
            status = "Sin conexión/API GitHub. Mostrando caché/local."
            if selectedProjectID.isEmpty { selectedProjectID = projects.first?.id ?? "" }
            await refreshUpdateStates()
            recomputeHealth()
        }
    }

    func refreshLocalState() {
        projects = Detector.resolveLocalPaths(for: projects, roots: settings.localRoots)
        recomputeHealth()
    }

    func recomputeHealth() {
        var h: [String: ProjectHealth] = [:]
        for p in projects { h[p.id] = ProjectActions.health(for: p) }
        health = h
    }

    func refreshUpdateStates() async {
        let snapshot = projects
        let result = await Task.detached(priority: .utility) { () -> Set<String> in
            var ids = Set<String>()
            for p in snapshot {
                guard p.localPath != nil else { continue }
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
                status = out.isEmpty ? "\(project.name) actualizado." : "\(project.name): \(out)"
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
        confirm.informativeText = "Se moverá a la papelera la copia local:\n\(project.localPath ?? "-")\n\nNo se borra el repo remoto."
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

    func openGitHub(_ project: HubProject) { ProjectActions.openURL(project.htmlURL) }
    func openLocal(_ project: HubProject) { if let p = project.localPath { ProjectActions.openPath(p) } }
    func openTerminal(_ project: HubProject) { if let p = project.localPath { ProjectActions.openTerminal(at: p) } }
    func copyClone(_ project: HubProject) {
        ProjectActions.copyToClipboard("git clone " + ProjectActions.gitCloneURL(for: project))
        status = "Comando git clone copiado para \(project.name)."
    }

    func patchSteam(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        let confirm = NSAlert()
        confirm.messageText = "Parchear Steam con Millennial"
        confirm.informativeText = "Esto hará backup del binario original de Steam (~/Library/Application Support/TheCastleHub/Backups/Steam/), cerrará Steam, aplicará Millennium sobre /Applications/Steam.app (modo overlap, conserva el bundle de Steam para Unity) y volverá a abrir Steam al terminar.\n\n¿Continuar?"
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Backup + Parchear + Iniciar")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        workingIDs.insert(project.id)
        status = "Aplicando parche Millennial a Steam..."
        lastError = ""
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do { return .success(try ProjectActions.patchSteam(project)) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success(let out):
                status = "Parche aplicado. \(out.suffix(200))"
                refreshLocalState()
            case .failure(let e):
                lastError = e.localizedDescription
                status = "Error al parchear Steam."
            }
            refreshLocalState()
        }
    }

    func restoreSteamOriginal(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        let confirm = NSAlert()
        confirm.messageText = "Restaurar Steam original"
        confirm.informativeText = "Esto cerrará Steam y restaurará el binario original desde el backup del hub. No borra el backup."
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Restaurar original")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        workingIDs.insert(project.id)
        status = "Restaurando Steam original..."
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do { return .success(try ProjectActions.restoreSteamOriginal()) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success(let out): status = out
            case .failure(let e): lastError = e.localizedDescription; status = "Error restaurando Steam original."
            }
            refreshLocalState()
        }
    }

    func revealConfig() {
        NSWorkspace.shared.selectFile(HubSettings.configPath, inFileViewerRootedAtPath: HubSettings.supportDir)
    }
}
