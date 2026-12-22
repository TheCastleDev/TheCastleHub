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

    // Self-update (TheCastleHub app)
    @Published var hubUpdateState: HubUpdateState = .idle
    @Published var hubLatestRelease: HubRelease? = nil

    // Tests
    @Published var testLogs: [String: String] = [:]
    @Published var testRunning: Set<String> = []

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
        await ProjectActions.refreshMillenniumLatestFromGitHub(force: true)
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
        let restoreSteam = project.kind == .steamPatch && ProjectActions.isMillenniumPatched()
        let confirm = NSAlert()
        confirm.messageText = "Quitar \(project.name)"
        confirm.informativeText = restoreSteam
            ? "Primero se restaurará Steam desde el backup y se quitarán los enlaces de Millennium. Después se moverá a la papelera la fuente local:\n\(project.localPath ?? "-")\n\nEl backup se conservará en:\n\(HubSettings.supportDir)/Backups/Steam/"
            : "Se moverá a la papelera la copia local:\n\(project.localPath ?? "-")\n\nNo se borra el repo remoto."
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Quitar")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        workingIDs.insert(project.id)
        status = "Quitando \(project.name)..."
        let settingsCopy = settings
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
                do {
                    if restoreSteam { _ = try ProjectActions.restoreSteamOriginal(project) }
                    try ProjectActions.removeLocal(project, settings: settingsCopy)
                    return .success(())
                }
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

    func runTest(for project: HubProject) {
        guard !testRunning.contains(project.id) else { return }
        testRunning.insert(project.id)
        status = "Probando \(project.name)..."
        Task {
            let result = await ProjectActions.test(project: project)
            testLogs[project.id] = result.details.joined(separator: "\n")
            testRunning.remove(project.id)
            status = result.ok ? "Test OK: \(project.name)" : "Test falló: \(project.name) — \(result.summary)"
            if !result.ok { lastError = result.summary }
        }
    }

    func isSteamPatched(_ project: HubProject) -> Bool {
        ProjectActions.isMillenniumPatched()
    }

    func steamMillenniumState(_ project: HubProject) -> MillenniumInstallState {
        ProjectActions.millenniumInstallState()
    }

    func refreshMillenniumRemote() {
        Task {
            await ProjectActions.refreshMillenniumLatestFromGitHub(force: true)
            refreshLocalState()
        }
    }

    func patchSteam(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        let installState = ProjectActions.millenniumInstallState()
        if installState == .installed {
            restoreSteamOriginal(project)
            return
        }
        let confirm = NSAlert()
        let repairing = installState == .needsRepair
        let updating = installState == .updateAvailable
        let latest = ProjectActions.latestMillenniumVersion
        confirm.messageText = repairing ? "Corregir Millennium en Steam" : (updating ? "Actualizar Millennium para Steam" : "Instalar Millennium para Steam")
        confirm.informativeText = repairing
            ? "Se detectó una instalación incompleta o restos de una instalación anterior. Se reutilizará el backup verificado de Steam si ya existe; se limpiarán los archivos temporales y se reconstruirá el bundle de Millennium con el icono Steam."
            : (updating
                ? "Hay una versión nueva de Millennium disponible (GitHub: \(latest)). Se conservará el backup original de Steam y se intentará descargar/paquetear e instalar la actualización.\n\nSi no se puede regenerar el payload, se usará el payload incluido en el Hub."
                : "Se descargará/actualizará la fuente de Millennium, se aplicará el parche macOS del Hub, se empaquetará el runtime y se instalará en Steam.\n\nSe guardará backup completo verificado de /Applications/Steam.app en:\n\(HubSettings.supportDir)/Backups/Steam/\nAl quitarlo se restaurará el bundle original.")
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: repairing ? "Corregir Millennium" : (updating ? "Actualizar Millennium" : "Descargar + Parchear + Instalar"))
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        workingIDs.insert(project.id)
        status = repairing ? "Corrigiendo Millennium..." : (updating ? "Actualizando Millennium..." : "Descargando/parcheando Millennium...")
        lastError = ""
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    let packageLog: String
                    do {
                        packageLog = try ProjectActions.updateMillenniumPayloadFromSource()
                    } catch {
                        // Si ya hay payload completo, permitir instalarlo igualmente.
                        if ProjectActions.millenniumPayloadIsCompleteForInstall() {
                            packageLog = "Aviso: no se pudo regenerar el payload desde la fuente (\(error.localizedDescription)). Se usará el payload incluido."
                        } else {
                            throw error
                        }
                    }
                    let installLog = try ProjectActions.patchSteam(project)
                    let combined = [packageLog, installLog].filter { !$0.isEmpty }.joined(separator: "\n")
                    return .success(combined)
                }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success(let out):
                status = "Millennium instalado. \(out.suffix(220))"
                refreshLocalState()
            case .failure(let e):
                lastError = e.localizedDescription
                status = "Error instalando Millennium."
            }
            refreshLocalState()
        }
    }

    func restoreSteamOriginal(_ project: HubProject) {
        guard !workingIDs.contains(project.id) else { return }
        let confirm = NSAlert()
        confirm.messageText = "Quitar Millennium de Steam"
        confirm.informativeText = "Steam se cerrará y /Applications/Steam.app se restaurará completo desde el backup. Después se abrirá Steam normal. El backup se conservará en:\n\(HubSettings.supportDir)/Backups/Steam/"
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Quitar Millennium + Iniciar Steam normal")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        workingIDs.insert(project.id)
        status = "Quitando Millennium y abriendo Steam normal..."
        Task {
            let res = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do { return .success(try ProjectActions.restoreSteamOriginal(project)) }
                catch { return .failure(error) }
            }.value
            workingIDs.remove(project.id)
            switch res {
            case .success(let out): status = out
            case .failure(let e): lastError = e.localizedDescription; status = "Error quitando Millennium."
            }
            refreshLocalState()
        }
    }

    func revealConfig() {
        NSWorkspace.shared.selectFile(HubSettings.configPath, inFileViewerRootedAtPath: HubSettings.supportDir)
    }

    // MARK: - TheCastleHub self-update

    func checkForHubUpdate(manual: Bool = false) {
        if case .checking = hubUpdateState { return }
        hubUpdateState = .checking
        if manual { status = "Buscando actualización de TheCastleHub..." }
        Task {
            do {
                let release = try await HubUpdater.fetchLatestRelease()
                hubLatestRelease = release
                if HubUpdater.isNewerRelease(release), let asset = HubUpdater.preferredAssetURL(for: release) {
                    let notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    hubUpdateState = .available(tag: release.tag_name, url: release.html_url, assetURL: asset, notes: notes)
                    status = "Actualización disponible: TheCastleHub \(release.tag_name)"
                } else {
                    hubUpdateState = .upToDate
                    if manual { status = "TheCastleHub está actualizado (\(HubUpdater.currentVersionString()))." }
                }
            } catch {
                hubUpdateState = .failed(error.localizedDescription)
                if manual {
                    lastError = error.localizedDescription
                    status = "No se pudo comprobar la actualización de TheCastleHub."
                }
            }
        }
    }

    func installHubUpdate() {
        guard case .available(let tag, _, _, _) = hubUpdateState, let release = hubLatestRelease else { return }
        let confirm = NSAlert()
        confirm.messageText = "Actualizar TheCastleHub"
        confirm.informativeText = "Se descargará \(tag) desde GitHub Releases, se instalará en /Applications/TheCastleHub.app y la app se reiniciará.\n\nSe pedirá permiso de administrador para reemplazar la app en /Applications."
        confirm.alertStyle = .informational
        confirm.addButton(withTitle: "Actualizar y reiniciar")
        confirm.addButton(withTitle: "Cancelar")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        hubUpdateState = .downloading(progress: "Descargando \(tag)...")
        status = "Descargando actualización de TheCastleHub \(tag)..."
        lastError = ""
        Task {
            do {
                hubUpdateState = .installing
                status = "Instalando TheCastleHub \(tag)..."
                let installedPath = try await HubUpdater.downloadAndInstall(release: release)
                status = "TheCastleHub \(tag) instalado en \(installedPath). Reiniciando..."
                HubUpdater.relaunchInstalledApp()
            } catch {
                hubUpdateState = .failed(error.localizedDescription)
                lastError = error.localizedDescription
                status = "No se pudo actualizar TheCastleHub."
            }
        }
    }
}
