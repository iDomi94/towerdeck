import Foundation
import Testing
@testable import TowerDeck

@MainActor
func makeModel() -> AppModel {
    let suite = "towerdeck-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    let store = ServerStore(defaults: defaults, keychainService: suite)
    return AppModel(store: store, defaults: defaults)
}

@Suite @MainActor struct AppModelTests {
    @Test func busyKeyCannotStartTwice() {
        let model = makeModel()
        let a = AppModel.containerBusyKey("a")
        #expect(model.tryStart(a))
        #expect(!model.tryStart(a))
        #expect(model.tryStart(AppModel.containerBusyKey("b")))
        model.finish(a)
        #expect(model.tryStart(a))
    }

    @Test func updateAllMarksEveryContainerBusy() {
        let model = makeModel()
        #expect(model.tryStart(AppModel.updateAllBusyKey))
        #expect(model.isContainerBusy("x"))
        model.finish(AppModel.updateAllBusyKey)
        #expect(!model.isContainerBusy("x"))
    }

    @Test func demoServerIdIsStable() {
        #expect(ServerConfig.demo().id == "demo")
    }

    @Test func serversPersistWithKeyInKeychain() {
        let suite = "towerdeck-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = ServerStore(defaults: defaults, keychainService: suite)
        let server = ServerConfig(id: "s1", name: "Tower", baseUrl: URL(string: "https://tower.local")!,
                                  apiKey: "k3y", allowSelfSigned: true, certFingerprint: "ab")
        store.save([server])
        #expect(store.load() == [server])
        // The key must not be written to UserDefaults.
        let raw = String(data: defaults.data(forKey: "servers") ?? Data(), encoding: .utf8) ?? ""
        #expect(!raw.contains("k3y"))
        store.save([])
        #expect(store.load().isEmpty)
    }

    @Test func removingActiveServerSelectsNext() {
        let model = makeModel()
        model.upsert(.demo())
        let other = ServerConfig(id: "x", name: "X", baseUrl: URL(string: "http://x")!, apiKey: "k")
        model.upsert(other)
        #expect(model.activeId == "x")
        model.remove("x")
        #expect(model.activeId == demoServerId)
        model.remove(demoServerId)
        #expect(model.active == nil)
    }

    /// Same flow as the Flutter app_flow_test: demo → dashboard → stop container.
    @Test func demoFlowStopsContainer() async throws {
        let model = makeModel()
        model.upsert(.demo())
        let api = try #require(model.api as? DemoAPI)
        api.latencyScale = 0

        let before = try await api.dashboard()
        #expect(before.hostname == "Demo-Tower")
        #expect(before.containersRunning == 7)

        let plex = try #require(try await api.containers().first { $0.name == "plex" })
        let ok = await model.run(busyKey: AppModel.containerBusyKey(plex.id)) { try await $0.containerAction(plex.id, .stop) }
        #expect(ok)
        #expect(model.toast == model.strings.actionDone)
        #expect(!model.isContainerBusy(plex.id))

        let after = try await api.dashboard()
        #expect(after.containersRunning == 6)
        #expect(try await api.containers().first { $0.id == plex.id }?.state == "EXITED")
    }

    @Test func failedActionShowsReadableError() async {
        let model = makeModel()
        model.upsert(.demo())
        let ok = await model.run { _ in throw UnraidApiError(kind: .forbidden, message: "Forbidden resource") }
        #expect(!ok)
        #expect(model.toast == model.strings.actionFailed(model.strings.errorForbidden))
    }
}

@Suite @MainActor struct LocalizationTests {
    @Test func germanAndEnglishStrings() {
        let model = makeModel()
        model.language = "de"
        #expect(model.strings.navStorage == "Speicher")
        #expect(model.strings.containersSummary(7, 9) == "7 von 9 laufen")
        #expect(model.strings.updatesAvailable(1) == "1 Update verfügbar")
        #expect(model.strings.updatesAvailable(3) == "3 Updates verfügbar")
        #expect(model.strings.parityRunning(42) == "Paritätsprüfung läuft – 42 %")
        model.language = "en"
        #expect(model.strings.navStorage == "Storage")
        #expect(model.strings.used("1 TB", "2 TB") == "1 TB of 2 TB used")
    }
}
