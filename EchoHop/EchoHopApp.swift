import SwiftUI

@main
struct EchoHopApp: App {
    @State private var appState = AppState()
    @AppStorage("appearanceMode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            ContentView(appState: appState)
                .onAppear {
                    appearanceMode.apply()
                }
                .onChange(of: appearanceModeRaw) { _, _ in
                    appearanceMode.apply()
                }
        }
        .defaultSize(width: 1120, height: 740)
    }
}
