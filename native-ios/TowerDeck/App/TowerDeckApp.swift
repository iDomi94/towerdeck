import SwiftUI

@main
struct TowerDeckApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(\.locale, model.locale)
                .preferredColorScheme(model.colorScheme)
        }
    }
}
