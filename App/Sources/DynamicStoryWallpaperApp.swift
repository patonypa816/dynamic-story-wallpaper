import SwiftUI

@main
struct DynamicStoryWallpaperApp: App {
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup(store.t("动态叙事壁纸", "Dynamic Story Wallpaper")) {
            ContentView(store: store)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(store.t("AI 创作…", "Create with AI…")) { store.startCreation() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .disabled(!store.canStartCreation)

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

                Menu(store.t("打开最近使用", "Open Recent")) {
                    if store.recentProjects.isEmpty {
                        Text(store.t("暂无最近项目", "No Recent Projects"))
                    } else {
                        ForEach(store.recentProjects) { item in
                            Button(item.title) {
                                store.openProject(at: URL(fileURLWithPath: item.path))
                            }
                        }
                        Divider()
                        Button(store.t("清除菜单", "Clear Menu")) {
                            store.clearRecentProjects()
                        }
                    }
                }

                Button(store.t("返回项目主页", "Back to Projects Home")) {
                    store.requestReturnHome()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(store.workspace == nil)

                Divider()

                Button(store.t("从磁盘重新加载", "Reload from Disk")) {
                    store.reloadFromDisk(forceRecipeReload: true)
                    store.showToast(store.t("已同步文件夹最新内容", "Synced latest folder contents"))
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(store.workspace == nil)

                Button(store.t("保存修改", "Save Changes")) {
                    store.saveCurrentRecipe()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(store.workspace == nil)

                Button(store.t("在访达中显示项目文件夹", "Reveal Project Folder in Finder")) {
                    if let ws = store.workspace {
                        store.revealInFinder(path: ws.rootURL.path)
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(store.workspace == nil)

                Divider()

                Button(store.t("导出动态壁纸...", "Export Dynamic Wallpaper...")) {
                    store.showExportSheet = true
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(store.workspace == nil)
            }

            CommandMenu(store.t("预览", "Preview")) {
                Button(store.isPlayingTimeline ? store.t("暂停全天预览", "Pause Day Preview") : store.t("播放全天预览", "Play Day Preview")) {
                    store.toggleTimelinePlayback()
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(store.workspace == nil)

                Button(store.t("上一幕", "Previous Moment")) {
                    store.stepKeyframe(delta: -1)
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(store.workspace == nil)

                Button(store.t("下一幕", "Next Moment")) {
                    store.stepKeyframe(delta: 1)
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(store.workspace == nil)

                Divider()

                Toggle(store.t("显示桌面安全区", "Show Desktop Safe Area"), isOn: $store.showSafeAreaOverlay)
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(store.workspace == nil)

                Toggle(store.t("显示右侧详情栏", "Show Inspector"), isOn: $store.showInspector)
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .disabled(store.workspace == nil)

                if store.recipe?.mode == .lighting {
                    Divider()

                    Button(store.t("检查画面对齐", "Check Alignment")) {
                        store.runQA(autoAlign: false)
                    }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(store.isBusy || store.isGeneratingFrames)

                    Button(store.t("自动校准微小偏移", "Auto-Align Frames")) {
                        store.runQA(autoAlign: true)
                    }
                    .keyboardShortcut("k", modifiers: [.command, .option])
                    .disabled(store.isBusy || store.isGeneratingFrames)
                }
            }
        }

        Settings {
            SettingsView(store: store)
        }
    }
}
