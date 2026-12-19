import SwiftUI
import SwiftData
import Darwin

@main
struct MDreaderApp: App {
    @StateObject private var settingsStore: SettingsStore
    let repository: DocRepository
    let zoomStore: ZoomStore
    let themeStore: ThemeStore
    let sessionStore: SessionStore
    let launch: DocumentLaunch

    init() {
        do {
            if let statistics = try DocumentStatisticsCommand.parse(
                arguments: Array(CommandLine.arguments.dropFirst())
            ) {
                statistics.run()
            }
            launch = DocumentLaunch(try DocumentOpenCommand.parse(
                arguments: Array(CommandLine.arguments.dropFirst())
            ))
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("\(error.localizedDescription)\n".utf8))
            Darwin.exit(2)
        }
        if let command = LibraryPathCommand.parse(
            arguments: Array(CommandLine.arguments.dropFirst())
        ) {
            // Keep the CLI alive for the workspace reply without opening a reader window.
            Task { @MainActor in Darwin.exit(await command.run()) }
            RunLoop.main.run()
            Darwin.exit(1)
        }

        let container: ModelContainer
        do {
            container = try DocRepository.makePersistentContainer()
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
        let settings = SettingsStore()
        repository = DocRepository(container: container)
        zoomStore = ZoomStore()
        themeStore = ThemeStore()
        sessionStore = SessionStore()
        _settingsStore = StateObject(wrappedValue: settings)
    }

    var body: some Scene {
        WindowGroup(for: UUID.self) { $docID in
            ContentView(initialDocID: docID, launch: launch)
                .environmentObject(settingsStore)
                .environment(\.mdRepository, repository)
                .environment(\.mdZoomStore, zoomStore)
                .environment(\.mdThemeStore, themeStore)
                .environment(\.mdSessionStore, sessionStore)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            DocumentSearchCommands()
            CommandGroup(replacing: .appInfo) {
                Button("关于 MDreader") {
                    AboutWindow.show()
                }
            }
        }
        Settings {
            SettingsView()
                .environmentObject(settingsStore)
        }
    }
}
