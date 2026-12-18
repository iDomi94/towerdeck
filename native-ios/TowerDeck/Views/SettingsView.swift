import SwiftUI

let sourceCodeUrl = URL(string: "https://github.com/halvar20000/towerdeck")!

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let s = model.strings
        Form {
            Section(s.servers) {
                ForEach(model.servers) { server in
                    NavigationLink {
                        ServerFormView(serverId: server.id, isRoot: false)
                    } label: {
                        HStack {
                            Image(systemName: "server.rack").foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading) {
                                Text(server.name).foregroundStyle(.primary)
                                Text(server.baseUrl.absoluteString).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if server.id == model.activeId {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .disabled(server.isDemo)
                    .swipeActions {
                        if server.isDemo {
                            Button(s.delete, systemImage: "trash", role: .destructive) { model.remove(server.id) }
                        }
                    }
                }
                NavigationLink {
                    ServerFormView(serverId: nil, isRoot: false)
                } label: {
                    Label(s.addServer, systemImage: "plus")
                }
            }

            Section(s.appearance) {
                Picker(s.appearance, selection: $model.themeMode) {
                    Text(s.themeSystem).tag(ThemeMode.system)
                    Text(s.themeLight).tag(ThemeMode.light)
                    Text(s.themeDark).tag(ThemeMode.dark)
                }
                .pickerStyle(.segmented)
                Picker(s.language, selection: $model.language) {
                    Text(s.languageSystem).tag(String?.none)
                    Text("Deutsch").tag(String?.some("de"))
                    Text("English").tag(String?.some("en"))
                }
            }

            Section(s.about) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.appTitle).font(.headline)
                    Text(s.aboutBody).font(.footnote).foregroundStyle(.secondary)
                    if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                        Text("Version \(version) (SwiftUI)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Link(destination: sourceCodeUrl) {
                    Label(s.sourceCode, systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
        }
        .navigationTitle(s.settings)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { model.sheet = nil } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(s.cancel)
            }
        }
    }
}
