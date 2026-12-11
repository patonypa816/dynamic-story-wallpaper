import SwiftUI

@main
struct DynamicStoryWallpaperApp: App {
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup(store.t("动态叙事壁纸工作台", "Dynamic Story Wallpaper")) {
            ContentView(store: store)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(store.t("新建光影线项目...", "New Lighting Project...")) {
                    store.promptCreateNewProject(mode: .lighting)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button(store.t("新建漫画线项目...", "New Comic Project...")) {
                    store.promptCreateNewProject(mode: .comic)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button(store.t("打开项目文件夹...", "Open Project Folder...")) {
                    store.promptOpenProject()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button(store.t("保存 project.json", "Save project.json")) {
                    store.saveCurrentRecipe()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(store.workspace == nil)
            }
        }

        Settings {
            SettingsSheetView(store: store)
                .frame(width: 600, height: 520)
        }
    }
}
