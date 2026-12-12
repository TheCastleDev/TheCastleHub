import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: HubModel

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                header
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(model.filteredProjects) { p in
                            ProjectCard(project: p)
                                .environmentObject(model)
                        }
                    }
                    .padding(20)
                    .padding(.bottom, 20)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.08, blue: 0.13),
                                    Color(red: 0.10, green: 0.11, blue: 0.16),
                                    Color.black.opacity(0.96)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color.blue.opacity(0.16), .clear], center: .topTrailing, startRadius: 20, endRadius: 700)
        }.ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("TheCastleHub")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Software de TheCastleDev — categoría \(model.category.rawValue).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $model.category) {
                ForEach(ProjectCategory.allCases, id: \.self) { c in
                    Text(c.rawValue).tag(c)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 180)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar", text: $model.search)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
            }
            .padding(10)
            .frame(width: 220)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: model.loading ? "arrow.clockwise" : "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.85))
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .help("Refrescar")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if !model.status.isEmpty || !model.lastError.isEmpty {
                    HStack(spacing: 8) {
                        if model.loading { ProgressView().controlSize(.mini) }
                        Text(model.lastError.isEmpty ? model.status : model.lastError)
                            .font(.caption2)
                            .foregroundStyle(model.lastError.isEmpty ? Color.secondary : Color.orange)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                Divider().overlay(.white.opacity(0.08))
            }
        }
    }
}

struct ProjectCard: View {
    @EnvironmentObject var model: HubModel
    let project: HubProject
    @State private var showHealth = false

    var body: some View {
        ZStack {
            banner
            HStack(spacing: 16) {
                icon
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(project.name)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        if project.kind == .steamPatch {
                            chip("STEAM PATCH", color: Color.purple.opacity(0.35), text: .white.opacity(0.9))
                        }
                        if project.localPath != nil {
                            chip("Instalado", color: .white.opacity(0.10), text: .white.opacity(0.75))
                        } else {
                            chip("No instalado", color: .white.opacity(0.08), text: .secondary)
                        }
                    }
                    Text(project.displayDescription)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        if let h = model.health[project.id] {
                            Circle()
                                .fill(h.ok ? Color.green : (project.localPath == nil ? Color.gray : Color.orange))
                                .frame(width: 7, height: 7)
                            Text(h.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !project.language.isEmpty {
                            Text("·").foregroundStyle(.secondary)
                            Text(project.language).font(.caption2).foregroundStyle(.secondary)
                        }
                        if let local = project.localPath {
                            Text("·").foregroundStyle(.secondary)
                            Text(local).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                Spacer(minLength: 12)
                HStack(spacing: 10) {
                    if project.kind == .steamPatch, project.localPath != nil, (model.health[project.id]?.ok != true) {
                        Button {
                            model.patchSteam(project)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "wand.and.stars")
                                Text("Parchear Steam").fontWeight(.semibold)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(red: 0.35, green: 0.45, blue: 0.95), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    actionButton
                    moreMenu
                }
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
        .alert("Salud · \(project.name)", isPresented: $showHealth) {
            Button("OK", role: .cancel) {}
        } message: {
            let h = model.health[project.id]
            let lines = (h?.details ?? ["Sin información."]).joined(separator: "\n")
            Text(lines)
        }
    }

    private var banner: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.18), Color.white.opacity(0.04)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // patrón/banner simple
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.18))
                        .frame(width: geo.size.height * 1.4, height: geo.size.height * 1.4)
                        .offset(x: -geo.size.height * 0.2, y: -geo.size.height * 0.2)
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(.white.opacity(0.05), lineWidth: 1)
                        .frame(width: 220, height: 220)
                        .rotationEffect(.degrees(18))
                        .offset(x: geo.size.width - 220, y: -40)
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(.white.opacity(0.04), lineWidth: 1)
                        .frame(width: 180, height: 180)
                        .rotationEffect(.degrees(18))
                        .offset(x: geo.size.width - 170, y: 10)
                }
            }
            .clipped()
        }
    }

    private var icon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: project.symbol)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 72, height: 72)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.12)))
    }

    private var actionButton: some View {
        let state = model.installState(for: project)
        return Button {
            model.primaryAction(for: project)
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
            .frame(minWidth: 132)
            .background(actionColor(for: state), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isWorking(state))
    }

    private var moreMenu: some View {
        Menu {
            Button { model.openGitHub(project) } label: { Label("Ver en GitHub", systemImage: "arrow.up.right.square") }
            Button { model.copyClone(project) } label: { Label("Copiar git clone", systemImage: "doc.on.doc") }
            if project.localPath != nil {
                Divider()
                Button { model.openLocal(project) } label: { Label("Abrir carpeta", systemImage: "folder") }
                Button { model.openTerminal(project) } label: { Label("Abrir en Terminal", systemImage: "terminal") }
            }
            Divider()
            Button { showHealth = true } label: { Label("Ver salud / estado", systemImage: "heart.text.square") }
            if project.kind == .steamPatch {
                Button { model.patchSteam(project) } label: { Label("Parchear Steam (backup+overlap)", systemImage: "wand.and.stars") }
                    .disabled(project.localPath == nil)
                Button { model.restoreSteamOriginal(project) } label: { Label("Restaurar Steam original", systemImage: "arrow.uturn.backward") }
            }
            Divider()
            if project.localPath == nil {
                Button { model.install(project) } label: { Label("Instalar fuente", systemImage: "arrow.down.circle") }
            } else {
                Button { model.update(project) } label: { Label("Actualizar", systemImage: "arrow.triangle.2.circlepath") }
                Button(role: .destructive) { model.remove(project) } label: { Label("Quitar", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func chip(_ text: String, color: Color, text textColor: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color, in: Capsule())
    }

    private var accent: Color {
        switch project.accentKey {
        case "millennium": return Color(red: 0.55, green: 0.35, blue: 0.95)
        case "hud": return Color(red: 0.98, green: 0.55, blue: 0.20)
        case "macprot": return Color(red: 0.30, green: 0.72, blue: 0.52)
        case "hub": return Color(red: 0.42, green: 0.58, blue: 0.98)
        default: return Color(red: 0.50, green: 0.55, blue: 0.70)
        }
    }

    private func actionColor(for state: ProjectInstallState) -> Color {
        switch state {
        case .notInstalled: return Color(red: 0.20, green: 0.68, blue: 0.42)
        case .updateAvailable: return Color(red: 0.95, green: 0.62, blue: 0.18)
        case .installed: return Color(red: 0.86, green: 0.30, blue: 0.32)
        case .working: return Color.white.opacity(0.18)
        }
    }

    private func isWorking(_ state: ProjectInstallState) -> Bool {
        if case .working = state { return true }
        return false
    }
}
