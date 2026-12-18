import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if model.active == nil {
                // Onboarding: nothing to go back to.
                NavigationStack { ServerFormView(serverId: nil) }
            } else {
                HomeTabs()
            }
        }
        .modifier(ToastOverlay())
        .sheet(item: $model.sheet) { sheet in
            NavigationStack {
                switch sheet {
                case .settings: SettingsView()
                case .addServer: ServerFormView(serverId: nil)
                case .editServer(let id): ServerFormView(serverId: id)
                }
            }
            .modifier(ToastOverlay())
            .environment(\.locale, model.locale)
        }
        .alert(
            "",
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
            presenting: model.confirmation
        ) { c in
            Button(model.strings.cancel, role: .cancel) {}
            Button(c.action, role: c.destructive ? .destructive : nil) { Task { await c.perform() } }
        } message: { c in
            Text(c.message)
        }
    }
}

/// Bottom tabs for the active server.
struct HomeTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let s = model.strings
        let alerts = (model.unread?.alert ?? 0) + (model.unread?.warning ?? 0)
        TabView(selection: $model.selectedTab) {
            Tab(s.navDashboard, systemImage: "square.grid.2x2", value: AppTab.dashboard) {
                NavigationStack { DashboardView() }
            }
            Tab(s.navDocker, systemImage: "shippingbox", value: AppTab.docker) {
                NavigationStack { DockerView() }
            }
            Tab(s.navVms, systemImage: "desktopcomputer", value: AppTab.vms) {
                NavigationStack { VmsView() }
            }
            Tab(s.navStorage, systemImage: "externaldrive", value: AppTab.storage) {
                NavigationStack { StorageView() }
            }
            Tab(s.navNotifications, systemImage: "bell", value: AppTab.notifications) {
                NavigationStack { NotificationsView() }
            }
            .badge(alerts)
        }
        // Rebuild every tab when the server changes, so no stale data shows.
        .id(model.activeId)
    }
}

/// Server switcher (title) and overflow menu shared by all server tabs.
struct ServerToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let s = model.strings
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Menu {
                        ForEach(model.servers) { server in
                            Button {
                                model.select(server.id)
                            } label: {
                                if server.id == model.activeId {
                                    Label(server.name, systemImage: "checkmark")
                                } else {
                                    Text(server.name)
                                }
                                Text(server.baseUrl.absoluteString)
                            }
                        }
                        Divider()
                        Button(s.addServer, systemImage: "plus") { model.sheet = .addServer }
                        Button(s.servers, systemImage: "slider.horizontal.3") { model.sheet = .settings }
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.active?.name ?? "").font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                            if model.active?.isDemo == true {
                                Image(systemName: "flask").font(.caption).accessibilityLabel(s.demoBanner)
                            }
                            if model.readOnly {
                                Image(systemName: "eye").font(.caption).accessibilityLabel(s.readOnlyBanner)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let server = model.active, !server.isDemo {
                            Button(s.webGui, systemImage: "safari") { openURL(server.baseUrl) }
                        }
                        Button(s.settings, systemImage: "gear") { model.sheet = .settings }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
    }
}

extension View {
    func serverToolbar() -> some View { modifier(ServerToolbar()) }
}
