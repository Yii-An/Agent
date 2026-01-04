import SwiftUI
import AppKit

@main
struct FluxApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var environment = AppEnvironment()

    init() {
        // Defer activation policy change to avoid nil NSApp during early init
        DispatchQueue.main.async {
            NSApp?.setActivationPolicy(.accessory)
        }
    }

    var body: some Scene {
        MenuBarExtra("Flux", systemImage: "bolt.fill") {
            MenuBarContentView()
                .environmentObject(appState)
                .environmentObject(environment)
                .task {
                    appState.startOnLaunchIfNeeded(
                        configService: environment.configScanService,
                        quotaService: environment.quotaService
                    )
                }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(appState)
                .environmentObject(environment)
        }
    }
}
