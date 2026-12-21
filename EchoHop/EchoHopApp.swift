import SwiftUI

@main
struct EchoHopApp: App {
    @State private var appState = AppState()
    @State private var updateChecker = UpdateChecker()
    @AppStorage("appearanceMode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            ContentView(appState: appState, updateChecker: updateChecker)
                .onAppear {
                    appearanceMode.apply()
                }
                .onChange(of: appearanceModeRaw) { _, _ in
                    appearanceMode.apply()
                }
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    updateChecker.presentAndCheck()
                }
            }
            CommandGroup(after: .help) {
                Divider()
                Link(destination: URL(string: "https://buymeacoffee.com/thomasjohnston")!) {
                    Label("Buy Me a Coffee...", systemImage: "cup.and.saucer.fill")
                }
            }
        }
    }
}
