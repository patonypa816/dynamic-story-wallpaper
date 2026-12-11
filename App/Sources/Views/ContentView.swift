import DynamicStoryCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Group {
            if store.workspace != nil && store.recipe != nil {
                workspaceShell
            } else {
                welcomeView
            }
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheetView(store: store)
                .frame(width: 600, height: 520)
        }
    }

    private var workspaceShell: some View {
        NavigationSplitView {
            List(StudioSection.allCases, selection: $store.selectedSection) { section in
                Label(section.title(in: store.appLanguage), systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 260)
            .safeAreaInset(edge: .bottom) {
                if let recipe = store.recipe, let ws = store.workspace {
                    VStack(alignment: .leading, spacing: 6) {
                        Divider()
                        Text(recipe.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(store.t(
                            "\(store.modeLabel(recipe.mode)) • \(store.frameImages.count)/\(recipe.keyframes.count) 帧已就绪",
                            "\(store.modeLabel(recipe.mode)) • \(store.frameImages.count)/\(recipe.keyframes.count) frames"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Button {
                            store.revealInFinder(path: ws.rootURL.path)
                        } label: {
                            Label(store.t("在访达中显示目录", "Reveal Folder"), systemImage: "folder")
                                .font(.caption)
                        }
                        .buttonStyle(.link)
                    }
                    .padding(12)
                }
            }
        } detail: {
            VStack(spacing: 0) {
                if let err = store.errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(err)
                            .font(.callout)
                            .lineLimit(2)
                        Spacer()
                        Button(store.t("关闭", "Dismiss")) { store.errorMessage = nil }
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.red.opacity(0.12))
                } else if let banner = store.statusBanner {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(banner)
                            .font(.callout)
                            .lineLimit(1)
                        Spacer()
                        Button(store.t("关闭", "Dismiss")) { store.statusBanner = nil }
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color.green.opacity(0.10))
                }

                Group {
                    switch store.selectedSection {
                    case .setup:
                        ProjectSetupView(store: store)
                    case .storyboard:
                        StoryboardEditorView(store: store)
                    case .review:
                        ReviewStudioView(store: store)
                    case .export:
                        ExportCenterView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay {
                if store.isBusy {
                    ZStack {
                        Color.black.opacity(0.28)
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.large)
                            Text(store.busyMessage.isEmpty ? store.t("处理中...", "Working...") : store.busyMessage)
                                .font(.headline)
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.reloadFromDisk()
                } label: {
                    Label(store.t("刷新目录", "Reload Folder"), systemImage: "arrow.clockwise")
                }
                .help(store.t("重新读取 project.json 与 frames/（同步外部 AI Agent 的改动）", "Reload project.json and frames/ (syncs changes made by external AI agents)"))

                Button {
                    store.saveCurrentRecipe()
                } label: {
                    Label(store.t("保存", "Save"), systemImage: "square.and.arrow.down")
                }

                Button {
                    store.promptOpenProject()
                } label: {
                    Label(store.t("打开项目", "Open Folder"), systemImage: "folder.badge.plus")
                }

                languageMenu

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label(store.t("密钥与设置", "API Keys"), systemImage: "key.fill")
                }
            }
        }
    }

    private var welcomeView: some View {
        VStack(spacing: 28) {
            HStack {
                Spacer()
                languageMenu
            }
            .padding(.horizontal, 8)

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                Image(systemName: "sun.and.horizon.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text(store.t("动态叙事壁纸工作台", "Dynamic Story Wallpaper"))
                    .font(.largeTitle.bold())
                Text(store.t(
                    "BYOK（自带密钥）开源 macOS 原生 24 小时动态壁纸工作台 —— 同时为创作者与 AI Agent 设计。",
                    "BYOK macOS native 24-hour dynamic wallpaper studio — built for both humans and AI agents."
                ))
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 620)
            }

            HStack(spacing: 16) {
                welcomeCard(
                    title: store.t("新建光影线项目", "New Lighting Project"),
                    subtitle: store.t(
                        "4~8 张对齐关键帧 + Linear RGB 线性光自动补帧，零重影实现 24 小时丝滑日夜过渡。",
                        "4–8 aligned keyframes + Linear RGB interpolation for smooth 24h lighting transitions."
                    ),
                    icon: "sun.max.fill"
                ) {
                    store.promptCreateNewProject(mode: .lighting)
                }

                welcomeCard(
                    title: store.t("新建漫画线项目", "New Comic Project"),
                    subtitle: store.t(
                        "8~24 幕独立剧情分镜，严格禁止像素混叠，按作息表切幕呈现 24 小时连环画。",
                        "8–24 independent story panels switched directly on schedule with zero ghosting."
                    ),
                    icon: "book.pages.fill"
                ) {
                    store.promptCreateNewProject(mode: .comic)
                }

                welcomeCard(
                    title: store.t("打开已有项目目录", "Open Existing Folder"),
                    subtitle: store.t(
                        "打开任意透明项目文件夹（包括你或 AI Agent 通过 `dsw` 生成的项目）直接审片微调。",
                        "Open any transparent project folder created by you or your AI agent via `dsw`."
                    ),
                    icon: "folder.fill"
                ) {
                    store.promptOpenProject()
                }
            }
            .frame(maxWidth: 860)

            Button {
                store.showSettingsSheet = true
            } label: {
                Label(store.t("配置 BYOK API 密钥（macOS 钥匙串）", "Configure BYOK API Keys (macOS Keychain)"), systemImage: "key.fill")
            }
            .buttonStyle(.bordered)

            Spacer(minLength: 0)
        }
        .padding(32)
    }

    private var languageMenu: some View {
        Menu {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    store.appLanguage = lang
                } label: {
                    if store.appLanguage == lang {
                        Label(lang.displayTitle(in: store.appLanguage), systemImage: "checkmark")
                    } else {
                        Text(lang.displayTitle(in: store.appLanguage))
                    }
                }
            }
        } label: {
            Label(store.appLanguage.isChinese ? "中/EN" : "EN/中", systemImage: "globe")
        }
        .help(store.t("切换界面语言（跟随系统 / 简体中文 / English）", "Switch UI Language (System / Chinese / English)"))
    }

    private func welcomeCard(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.title)
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 145, alignment: .topLeading)
            .padding(16)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
