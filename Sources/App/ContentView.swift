import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: HubModel

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading) {
                HStack {
                    Text("Juegos").font(.headline)
                    Spacer()
                    Button("+") { model.addGame() }
                }.padding([.horizontal, .top], 10)
                List(selection: $model.selectedGameID) {
                    ForEach(model.settings.games) { g in
                        VStack(alignment: .leading) {
                            Text(g.name).font(.body)
                            Text((g.executable as NSString).lastPathComponent)
                                .font(.caption).foregroundStyle(.secondary)
                        }.tag(g.id)
                    }
                }
            }
            .frame(minWidth: 260)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("TheCastle's GamingHub").font(.title2).bold()
                        Spacer()
                        Button("Refrescar") { model.refresh() }
                        Button("Config") { model.revealConfig() }
                    }
                    Text(model.status).font(.caption).foregroundStyle(.secondary)

                    GroupBox("Entorno detectado") {
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                            GridRow { Text("MacProt runtime").foregroundStyle(.secondary); Picker("", selection: Binding(get: { model.settings.defaultRuntimePath }, set: { model.settings.defaultRuntimePath = $0; model.persist() })) {
                                Text("(ninguno)").tag("")
                                ForEach(model.runtimes) { r in Text(r.name).tag(r.path) }
                            }.labelsHidden().frame(maxWidth: 520) }
                            GridRow { Text("TheCastleHUD").foregroundStyle(.secondary); Picker("", selection: Binding(get: { model.settings.theCastleHUDPath }, set: { model.settings.theCastleHUDPath = $0; model.persist() })) {
                                Text("(no detectado)").tag("")
                                ForEach(model.huds) { h in Text(h.name).tag(h.path) }
                            }.labelsHidden().frame(maxWidth: 520) }
                            GridRow { Text("NVK ICD").foregroundStyle(.secondary); TextField("/Library/GPUBundles/nvmtl/nvk_icd.json", text: Binding(get: { model.settings.nvkIcdPath }, set: { model.settings.nvkIcdPath = $0; model.persist() })).textFieldStyle(.roundedBorder).frame(maxWidth: 520) }
                        }
                    }

                    if model.selectedGame != nil {
                        GroupBox("Perfil de juego") {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Nombre", text: binding(\.name)).textFieldStyle(.roundedBorder)
                                TextField("Ejecutable (.exe)", text: binding(\.executable)).textFieldStyle(.roundedBorder)
                                TextField("Prefijo (WINEPREFIX)", text: binding(\.prefixPath)).textFieldStyle(.roundedBorder)
                                HStack {
                                    Text("Runtime MacProt")
                                    Picker("", selection: binding(\.runtimePath)) {
                                        Text("(usar default)").tag("")
                                        ForEach(model.runtimes) { r in Text(r.name).tag(r.path) }
                                    }.labelsHidden()
                                }
                                TextField("Argumentos", text: binding(\.arguments)).textFieldStyle(.roundedBorder)
                                TextField("Env extra (KEY=VAL ...)", text: binding(\.envExtra)).textFieldStyle(.roundedBorder)
                                HStack {
                                    Toggle("Mando (PROTON_ENABLE_HIDRAW=1)", isOn: binding(\.enableHidraw))
                                    Toggle("Metal HUD (MTL_HUD_ENABLED)", isOn: binding(\.metalHud))
                                    Toggle("TheCastleHUD", isOn: binding(\.useTheCastleHUD))
                                }
                                TextField("DXVK_HUD (ej: fps,frametimes,gpuload)", text: binding(\.dxvkHud)).textFieldStyle(.roundedBorder)

                                HStack {
                                    Button("Lanzar") { model.launchSelected() }.buttonStyle(.borderedProminent)
                                    Button("Borrar", role: .destructive) { model.deleteSelected() }
                                }
                            }
                        }
                    } else {
                        Text("Añade un juego para empezar.").foregroundStyle(.secondary)
                    }

                    GroupBox("Último lanzamiento") {
                        Text(model.log.isEmpty ? "Sin lanzamientos todavía." : model.log)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
            }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<GameProfile, T>) -> Binding<T> {
        Binding(get: {
            model.selectedGame?[keyPath: keyPath] ?? GameProfile(name: "", executable: "", prefixPath: "")[keyPath: keyPath]
        }, set: { newValue in
            model.updateSelected { $0[keyPath: keyPath] = newValue }
        })
    }
}
