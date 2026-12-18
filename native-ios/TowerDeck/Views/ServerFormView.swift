import SwiftUI

/// Add a new server (onboarding) or edit an existing one.
struct ServerFormView: View {
    @Environment(AppModel.self) private var model
    let serverId: String?
    /// Root of a sheet (shows Cancel) rather than pushed from Settings.
    var isRoot = true

    @State private var address = ""
    @State private var name = ""
    @State private var key = ""
    @State private var allowSelfSigned = false
    @State private var readOnly = false
    @State private var busy = false
    @State private var showKeyField = false
    @State private var error: String?
    @State private var authorizing: AuthorizeRequest?
    @State private var loaded = false

    private var existing: ServerConfig? { model.servers.first { $0.id == serverId } }
    private var inSheet: Bool { model.sheet != nil && isRoot }

    var body: some View {
        let s = model.strings
        let editing = existing != nil
        Form {
            if !editing {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 52))
                            .foregroundStyle(Color.accentColor)
                        Text(s.welcomeTitle).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        Text(s.welcomeBody).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                TextField(s.serverAddress, text: $address, prompt: Text(s.serverAddressHint))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(s.serverName, text: $name)
            } header: {
                Text(s.serverAddress)
            }

            Section {
                Toggle(s.allowSelfSigned, isOn: $allowSelfSigned)
            } footer: {
                Text(s.allowSelfSignedHelp)
            }

            if !showKeyField {
                Section {
                    Picker(s.accessLevel, selection: $readOnly) {
                        Label(s.accessFull, systemImage: "lock.open").tag(false)
                        Label(s.accessReadOnly, systemImage: "eye").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(s.accessLevel)
                }
                Section {
                    Button {
                        authorizeViaWebGui()
                    } label: {
                        Label(s.connectWithWebGui, systemImage: "person.badge.key")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    VStack(spacing: 12) {
                        Text(s.connectWithWebGuiHelp)
                        Button(s.orEnterKey) { withAnimation { showKeyField = true } }
                            .font(.subheadline)
                    }
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                }
            } else {
                Section {
                    SecureField(s.apiKey, text: $key, prompt: Text(editing ? "••••••••" : s.apiKey))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(s.apiKey)
                }
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        Text(editing ? s.save : s.testAndSave)
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    VStack(spacing: 12) {
                        Text(s.apiKeyHelp)
                        if !editing {
                            Button(s.connectWithWebGui) { withAnimation { showKeyField = false } }
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            if busy {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(s.connecting)
                    }
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            if !editing && !model.hasDemo {
                Section {
                    Button(s.tryDemo, systemImage: "play.circle") {
                        model.upsert(.demo())
                        model.selectedTab = .dashboard
                        model.sheet = nil
                    }
                } footer: {
                    Text(s.tryDemoHelp)
                }
            }
        }
        .disabled(busy)
        .navigationTitle(editing ? s.editServer : s.addServer)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if inSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.cancel) { model.sheet = nil }
                }
            }
            if let existing {
                ToolbarItem(placement: .destructiveAction) {
                    Button(s.removeServer, systemImage: "trash", role: .destructive) {
                        model.confirm(s.removeServerConfirm(existing.name), action: s.delete, destructive: true) {
                            model.remove(existing.id)
                            model.sheet = nil
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $authorizing) { request in
            AuthorizeView(baseUrl: request.baseUrl, readOnly: request.readOnly,
                          allowSelfSigned: request.allowSelfSigned) { apiKey in
                authorizing = nil
                guard let apiKey else { return }
                key = apiKey
                Task { await connect() }
            }
            .environment(model)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let existing {
                address = existing.baseUrl.absoluteString
                name = existing.name
                allowSelfSigned = existing.allowSelfSigned
                showKeyField = true
            }
        }
    }

    private func authorizeViaWebGui() {
        guard let base = parseServerAddress(address) else {
            error = model.strings.serverAddressInvalid
            return
        }
        error = nil
        // Take the settings now: the cover's content would otherwise see stale values.
        authorizing = AuthorizeRequest(baseUrl: base, readOnly: readOnly, allowSelfSigned: allowSelfSigned)
    }

    private func connect() async {
        let s = model.strings
        guard var base = parseServerAddress(address) else {
            error = s.serverAddressInvalid
            return
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let apiKey = trimmed.isEmpty ? existing?.apiKey : trimmed else {
            error = s.apiKey
            return
        }
        busy = true
        error = nil
        defer { busy = false }

        // Keep the pinned certificate only if the address did not change.
        var pinned = existing?.baseUrl == base ? existing?.certFingerprint : nil
        do {
            var client = makeClient(base, apiKey, pinned)
            var probe: Probe
            do {
                probe = try await UnraidAPI(client: client).probe()
            } catch let e as UnraidApiError {
                // A WebGUI with "Use SSL" redirects http → https; follow it once.
                guard e.kind == .redirect, let target = e.redirectTo, target.scheme == "https",
                      let host = target.host() else { throw e }
                var c = URLComponents()
                c.scheme = "https"
                c.host = host
                c.port = target.port
                base = c.url!
                address = base.absoluteString
                model.toast = s.switchedToHttps
                pinned = nil
                client = makeClient(base, apiKey, pinned)
                probe = try await UnraidAPI(client: client).probe()
            }
            let fingerprint = client.observedFingerprint ?? pinned
            let trimmedName = name.trimmingCharacters(in: .whitespaces)
            let server = ServerConfig(
                id: existing?.id ?? ServerConfig.newId(),
                name: trimmedName.isEmpty ? probe.hostname : trimmedName,
                baseUrl: base,
                apiKey: apiKey,
                allowSelfSigned: allowSelfSigned,
                certFingerprint: allowSelfSigned ? fingerprint : nil
            )
            model.upsert(server)
            model.toast = s.connectedTo(probe.hostname)
            model.selectedTab = .dashboard
            model.sheet = nil
        } catch {
            self.error = model.describe(error)
        }
    }

    private func makeClient(_ base: URL, _ key: String, _ pinned: String?) -> UnraidClient {
        UnraidClient(baseUrl: base, apiKey: key, allowSelfSigned: allowSelfSigned, pinnedFingerprint: pinned)
    }
}

/// What the WebGUI sign-in needs, fixed when the user taps the button.
private struct AuthorizeRequest: Identifiable {
    let id = UUID()
    let baseUrl: URL
    let readOnly: Bool
    let allowSelfSigned: Bool
}
