import Foundation
import Observation
import SwiftUI

enum ThemeMode: String, CaseIterable { case system, light, dark }

enum AppTab: Hashable { case dashboard, docker, vms, storage, notifications }

enum AppSheet: Identifiable, Hashable {
    case settings, addServer, editServer(String)

    var id: Self { self }
}

/// App-wide state: saved servers, the API for the active one, settings,
/// running actions and the toast message.
@MainActor
@Observable
final class AppModel {
    @ObservationIgnored private let store: ServerStore
    @ObservationIgnored private let defaults: UserDefaults

    private(set) var servers: [ServerConfig] = []
    private(set) var activeId: String?

    /// Roles of the active key; empty = unknown or custom permissions.
    private(set) var roles: [String] = []

    var themeMode: ThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: "themeMode") }
    }

    /// nil = follow the system language.
    var language: String? {
        didSet {
            defaults.set(language, forKey: "locale")
            strings = Self.strings(for: language)
        }
    }

    private(set) var strings: Strings

    /// Keys of actions that are still running (e.g. `container:<id>`), so the
    /// UI can show progress and ignore repeated taps. Unraid runs every request
    /// it gets, and parallel updates of one container leave it stopped.
    private(set) var busy: Set<String> = []

    var toast: String?
    var selectedTab: AppTab = .dashboard

    var sheet: AppSheet?
    var confirmation: Confirmation?

    /// Asks before running `perform` (shown as an alert by the root view).
    func confirm(_ message: String, action: String? = nil, destructive: Bool = false,
                 perform: @escaping () async -> Void) {
        confirmation = Confirmation(message: message, action: action ?? strings.confirm,
                                    destructive: destructive, perform: perform)
    }

    /// Unread counts from the latest dashboard poll, for the tab badge.
    var unread: NotificationCounts?

    @ObservationIgnored private var cachedApi: (id: String, api: ServerAPI)?
    /// Kept alive so demo state (stopped containers etc.) survives server switches.
    @ObservationIgnored private lazy var demoApi = DemoAPI()

    init(store: ServerStore = ServerStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        themeMode = ThemeMode(rawValue: defaults.string(forKey: "themeMode") ?? "") ?? .system
        let lang = defaults.string(forKey: "locale")
        language = lang
        strings = Self.strings(for: lang)

        servers = store.load()
        let saved = store.loadActiveId()
        activeId = servers.contains { $0.id == saved } ? saved : servers.first?.id
        refreshRoles()
    }

    // MARK: Servers

    var active: ServerConfig? { servers.first { $0.id == activeId } }

    var hasDemo: Bool { servers.contains { $0.isDemo } }

    func upsert(_ server: ServerConfig, select: Bool = true) {
        servers = servers.filter { $0.id != server.id } + [server]
        store.save(servers)
        if select { activeId = server.id }
        store.saveActiveId(activeId)
        if cachedApi?.id == server.id { cachedApi = nil }
        refreshRoles()
    }

    func remove(_ id: String) {
        servers.removeAll { $0.id == id }
        store.save(servers)
        if activeId == id { activeId = servers.first?.id }
        store.saveActiveId(activeId)
        if cachedApi?.id == id { cachedApi = nil }
        refreshRoles()
    }

    func select(_ id: String) {
        guard id != activeId else { return }
        activeId = id
        store.saveActiveId(id)
        unread = nil
        refreshRoles()
    }

    static func client(for s: ServerConfig) -> UnraidClient {
        UnraidClient(baseUrl: s.baseUrl, apiKey: s.apiKey, allowSelfSigned: s.allowSelfSigned,
                     pinnedFingerprint: s.certFingerprint)
    }

    /// API for the currently selected server.
    var api: ServerAPI? {
        guard let server = active else { return nil }
        if server.isDemo { return demoApi }
        if let cachedApi, cachedApi.id == server.id { return cachedApi.api }
        let api = UnraidAPI(client: Self.client(for: server))
        cachedApi = (server.id, api)
        return api
    }

    // MARK: Roles

    /// Only ADMIN may change containers, VMs and the array (VIEWER, GUEST and
    /// CONNECT keys get "Forbidden resource"), so the UI hides action buttons
    /// instead of failing on tap.
    var readOnly: Bool {
        if roles.isEmpty { return false } // custom permissions – let the server decide
        return !roles.contains("ADMIN")
    }

    func refreshRoles() {
        roles = []
        guard let api, let id = activeId else { return }
        Task {
            guard let probe = try? await api.probe(), id == activeId else { return }
            roles = probe.roles
        }
    }

    // MARK: Actions

    static func containerBusyKey(_ id: String) -> String { "container:\(id)" }
    static let updateAllBusyKey = "update-all"

    func isContainerBusy(_ id: String) -> Bool {
        busy.contains(Self.containerBusyKey(id)) || busy.contains(Self.updateAllBusyKey)
    }

    func tryStart(_ key: String) -> Bool {
        if busy.contains(key) { return false }
        busy.insert(key)
        return true
    }

    func finish(_ key: String) { busy.remove(key) }

    /// Runs a mutation and shows the result as a toast.
    @discardableResult
    func run(busyKey: String? = nil, success: String? = nil,
             _ action: @escaping (ServerAPI) async throws -> Void) async -> Bool {
        guard let api else { return false }
        if let busyKey {
            guard tryStart(busyKey) else { return false }
            toast = strings.actionRunning
        }
        defer { if let busyKey { finish(busyKey) } }
        do {
            try await action(api)
            toast = success ?? strings.actionDone
            return true
        } catch {
            toast = strings.actionFailed(describe(error))
            return false
        }
    }

    func describe(_ error: Error) -> String {
        guard let e = error as? UnraidApiError else { return error.localizedDescription }
        switch e.kind {
        case .unauthorized: return strings.errorUnauthorized
        case .forbidden: return strings.errorForbidden
        case .network, .timeout: return strings.errorNetwork
        case .tls: return strings.errorTls
        case .unsupported: return strings.errorUnsupported
        default: return e.message
        }
    }

    // MARK: Localisation

    var locale: Locale {
        language.map(Locale.init(identifier:)) ?? Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }

    private static func strings(for language: String?) -> Strings {
        let lang = language ?? Bundle.main.preferredLocalizations.first ?? "en"
        let bundle = Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return Strings(bundle: bundle, locale: Locale(identifier: lang))
    }

    var colorScheme: ColorScheme? {
        switch themeMode {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
