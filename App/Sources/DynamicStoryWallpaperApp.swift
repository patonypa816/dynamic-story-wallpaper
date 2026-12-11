import SwiftUI

@main
struct DynamicStoryWallpaperApp: App {
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup("Dynamic Story Wallpaper") {
            ContentView(store: store)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Lighting Project...") {
                    store.promptCreateNewProject(mode: .lighting)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Comic Project...") {
                    store.promptCreateNewProject(mode: .comic)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Open Project Folder...") {
                    store.promptOpenProject()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button("Save project.json") {
                    store.saveCurrentRecipe()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(store.workspace == nil)
            }
        }

        Settings {
            SettingsSheetView(store: store)
                .frame(width: 560, height: 460)
        }
    }
}
