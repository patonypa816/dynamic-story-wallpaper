import SwiftUI

@main
struct DynamicStoryWallpaperApp: App {
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup(store.t("动态叙事壁纸", "Dynamic Story Wallpaper")) {
            ContentView(store: store)
                .frame(minWidth: 920, minHeight: 620)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(store.t("新建光影渐变壁纸...", "New Lighting Wallpaper...")) {
                    store.promptCreateNewProject(mode: .lighting, driver: .solar)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button(store.t("新建 24 小时连环画壁纸...", "New Story Wallpaper...")) {
                    store.promptCreateNewProject(mode: .comic, driver: .time)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button(store.t("打开壁纸项目...", "Open Wallpaper Project...")) {
                    store.promptOpenProject()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button(store.t("保存修改", "Save Changes")) {
                    store.saveCurrentRecipe()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(store.workspace == nil)

                Divider()

                Button(store.t("导出动态壁纸...", "Export Wallpaper...")) {
                    store.showExportSheet = true
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(store.workspace == nil)
            }
        }

        Settings {
            SettingsSheetView(store: store)
                .frame(width: 560, height: 460)
        }
    }
}
