import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: HubModel

    var body: some View {
        ZStack {
            background
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 240, ideal: 260, max: 320)
            } detail: {
                detail
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.10, blue: 0.18),
                                    Color(red: 0.10, green: 0.14, blue: 0.24),
                                    Color.black.opacity(0.92)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color.blue.opacity(0.25), .clear], center: .topTrailing, startRadius: 20, endRadius: 700)
            RadialGradient(colors: [Color.purple.opacity(0.18), .clear], center: .bottomLeading, startRadius: 20, endRadius: 700)
        }.ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("TheCastle’s").font(.caption).foregroundStyle(.secondary)
                    Text("GamingHub").font(.headline).foregroundStyle(.white)
                }
            }
            .padding(.top, 18)
            .padding(.horizontal, 14)

            VStack(alignment: .leading, spacing: 6) {
                sidebarItem("Todos", icon: "square.grid.2x2", filter: .all)
                sidebarItem("Fijados", icon: "pin.fill", filter: .pinned)
                sidebarItem("Locales", icon: "externaldrive.fill", filter: .local)
                sidebarItem("Solo GitHub", icon: "cloud.fill", filter: .remote)
            }
            .padding(.horizontal, 8)

            Divider().overlay(.white.opacity(0.08)).padding(.horizontal, 12)

            Text("PROYECTOS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 16)
            List(selection: $model.selectedProjectID) {
                ForEach(model.filteredProjects) { p in
                    HStack(spacing: 10) {
                        Image(systemName: p.symbol)
                            .frame(width: 18)
                            .foregroundStyle(accent(for: p))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).foregroundStyle(.white).lineLimit(1)
                            Text(p.localPath == nil ? "GitHub" : "Local")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.isPinned(p) {
                            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .tag(p.id)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            VStack(alignment: .leading, spacing: 6) {
                if model.loading { ProgressView().controlSize(.small) }
                Text(model.status).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                if !model.lastError.isEmpty {
                    Text(model.lastError).font(.caption2).foregroundStyle(.orange).lineLimit(3)
                }
            }
            .padding(14)
        }
        .background(Color.black.opacity(0.18))
    }

    private func sidebarItem(_ title: String, icon: String, filter: HubModel.ProjectFilter) -> some View {
        Button {
            model.filter = filter
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .foregroundStyle(model.filter == filter ? .white : .secondary)
            .background(model.filter == filter ? Color.white.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                hero
                sectionTitle("Colección gaming")
                projectsGrid
                if let p = model.selectedProject {
                    sectionTitle("Detalles")
                    projectDetail(p)
                }
            }
            .padding(24)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TheCastle’s GamingHub")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Tus proyectos de gaming de TheCastleDev (tag: gaming) en un solo lugar.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar proyecto", text: $model.search)
                    .textFieldStyle(.plain)
            }
            .padding(10)
            .frame(width: 280)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button {
                Task { await model.refresh() }
            } label: {
                Label("Refrescar", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var hero: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(model.featured) { p in
                    Button { model.selectedProjectID = p.id } label: {
                        HeroCard(project: p, accent: accent(for: p))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var projectsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16)], spacing: 16) {
            ForEach(model.filteredProjects) { p in
                Button { model.selectedProjectID = p.id } label: {
                    ProjectCard(project: p, accent: accent(for: p), selected: model.selectedProjectID == p.id, pinned: model.isPinned(p))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func projectDetail(_ p: HubProject) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [accent(for: p).opacity(0.9), accent(for: p).opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: p.symbol).font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 84, height: 84)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(p.name).font(.title2.bold()).foregroundStyle(.white)
                        if p.isPrivate { badge("Privado", color: .orange) }
                        if p.localPath != nil { badge("Instalado", color: .white.opacity(0.14), text: .secondary) }
                    }
                    Text(p.displayDescription).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(p.topics.prefix(6), id: \.self) { t in
                            badge("#\(t)", color: .white.opacity(0.18), text: .secondary)
                        }
                    }
                }
                Spacer()
                HStack(spacing: 10) {
                    actionButton(for: p)
                    moreMenu(for: p)
                }
            }

            Divider().overlay(.white.opacity(0.08))
            HStack(spacing: 20) {
                meta("Repo", p.fullName)
                meta("Lenguaje", p.language.isEmpty ? "—" : p.language)
                meta("Actualizado", p.shortUpdated)
                meta("Local", p.localPath ?? "No instalado")
            }
            .font(.caption)
        }
        .padding(18)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.08)))
    }

    private func actionButton(for p: HubProject) -> some View {
        let state = model.installState(for: p)
        return Button {
            model.primaryAction(for: p)
        } label: {
            HStack(spacing: 8) {
                if case .working = state {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: state.systemImage)
                }
                Text(state.title).fontWeight(.semibold)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minWidth: 140)
            .background(actionColor(for: state), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isWorking(state))
    }

    private func moreMenu(for p: HubProject) -> some View {
        Menu {
            Button { model.openGitHub(p) } label: { Label("Ver en GitHub", systemImage: "arrow.up.right.square") }
            Button { model.copyClone(p) } label: { Label("Copiar git clone", systemImage: "doc.on.doc") }
            Divider()
            if p.localPath != nil {
                Button { model.openLocal(p) } label: { Label("Abrir carpeta", systemImage: "folder") }
                Button { model.openTerminal(p) } label: { Label("Abrir en Terminal", systemImage: "terminal") }
                Divider()
                Button { model.update(p) } label: { Label("Actualizar", systemImage: "arrow.triangle.2.circlepath") }
                Button(role: .destructive) { model.remove(p) } label: { Label("Quitar", systemImage: "trash") }
            } else {
                Button { model.install(p) } label: { Label("Instalar", systemImage: "arrow.down.circle") }
            }
            Divider()
            Button { model.togglePin(p) } label: { Label(model.isPinned(p) ? "Desfijar" : "Fijar", systemImage: model.isPinned(p) ? "pin.slash" : "pin") }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.system(size: 24))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func actionColor(for state: ProjectInstallState) -> Color {
        switch state {
        case .notInstalled: return Color(red: 0.20, green: 0.68, blue: 0.42)      // verde
        case .updateAvailable: return Color(red: 0.95, green: 0.62, blue: 0.18)    // naranja
        case .installed: return Color(red: 0.86, green: 0.30, blue: 0.32)         // rojo (quitar)
        case .working: return Color.white.opacity(0.18)
        }
    }

    private func isWorking(_ state: ProjectInstallState) -> Bool {
        if case .working = state { return true }
        return false
    }

    private func meta(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(k.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(v).foregroundStyle(.white).lineLimit(2).textSelection(.enabled)
        }
    }

    private func badge(_ text: String, color: Color, text textColor: Color = .white) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color, in: Capsule())
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.title3.bold()).foregroundStyle(.white).padding(.top, 4)
    }

    private func accent(for p: HubProject) -> Color {
        switch p.accentKey {
        case "hud": return Color(red: 0.98, green: 0.55, blue: 0.20)
        case "macprot": return Color(red: 0.30, green: 0.72, blue: 0.52)
        case "hub": return Color(red: 0.42, green: 0.58, blue: 0.98)
        default: return Color(red: 0.58, green: 0.46, blue: 0.95)
        }
    }
}

struct HeroCard: View {
    let project: HubProject
    let accent: Color
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [accent, accent.opacity(0.35), Color.black.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: project.symbol).font(.title2).foregroundStyle(.white)
                    Spacer()
                    Text(project.primaryTopic.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text(project.name).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text(project.displayDescription).font(.callout).foregroundStyle(.white.opacity(0.88)).lineLimit(2)
            }
            .padding(20)
        }
        .frame(width: 420, height: 220)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.12)))
        .shadow(color: accent.opacity(0.25), radius: 18, y: 8)
    }
}

struct ProjectCard: View {
    let project: HubProject
    let accent: Color
    let selected: Bool
    let pinned: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.85), Color.white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 120)
                Image(systemName: project.symbol)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if pinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .padding(8)
                        .foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text(project.displayDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack {
                Text(project.localPath == nil ? "GitHub" : "Local")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(project.shortUpdated).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.white.opacity(selected ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(selected ? accent.opacity(0.8) : .white.opacity(0.07), lineWidth: selected ? 1.5 : 1))
    }
}
