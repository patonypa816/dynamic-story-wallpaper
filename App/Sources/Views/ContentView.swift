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
        .overlay(alignment: .bottom) {
            floatingToastOverlay
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheetView(store: store)
                .frame(width: 580, height: 470)
        }
    }

    private var workspaceShell: some View {
        NavigationSplitView {
            List(StudioSection.allCases, selection: $store.selectedSection) { section in
                Label(section.title(in: store.appLanguage), systemImage: section.systemImage)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 260)
            .safeAreaInset(edge: .bottom) {
                if let recipe = store.recipe, let ws = store.workspace {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: recipe.mode == .lighting ? "sun.max.fill" : "book.pages.fill")
                                .font(.callout)
                                .foregroundStyle(.tint)
                                .frame(width: 26, height: 26)
                                .background(.tint.opacity(0.14), in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Text(recipe.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(store.t(
                                    "\(store.modeLabel(recipe.mode)) · \(store.frameImages.count)/\(recipe.keyframes.count) 帧",
                                    "\(store.modeLabel(recipe.mode)) · \(store.frameImages.count)/\(recipe.keyframes.count) frames"
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Button {
                                store.revealInFinder(path: ws.rootURL.path)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help(store.t("在访达中显示项目文件夹", "Reveal Project Folder in Finder"))
                        }

                        ProgressView(
                            value: Double(store.frameImages.count),
                            total: Double(max(1, recipe.keyframes.count))
                        )
                        .controlSize(.small)
                    }
                    .padding(12)
                    .studioGlassSurface(cornerRadius: 14)
                    .padding(12)
                }
            }
        } detail: {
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
            .navigationTitle(store.recipe?.title ?? store.t("动态叙事壁纸工作台", "Dynamic Story Wallpaper"))
            .navigationSubtitle(store.selectedSection.title(in: store.appLanguage))
            .overlay {
                if store.isBusy {
                    ZStack {
                        Color.black.opacity(0.24)
                            .ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .controlSize(.large)
                            Text(store.busyMessage.isEmpty ? store.t("处理中...", "Working...") : store.busyMessage)
                                .font(.headline)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 22)
                        .studioGlassSurface(cornerRadius: 20)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.reloadFromDisk()
                    store.showToast(store.t("已同步磁盘目录", "Reloaded folder from disk"))
                } label: {
                    Label(store.t("刷新目录", "Reload Folder"), systemImage: "arrow.clockwise")
                }
                .help(store.t("重新读取 project.json 与 frames/（同步外部 AI Agent 的改动）", "Reload project.json and frames/"))

                Button {
                    store.saveCurrentRecipe()
                } label: {
                    Label(store.t("保存", "Save"), systemImage: "square.and.arrow.down")
                }
                .help(store.t("保存当前配方", "Save project.json"))

                Button {
                    store.promptOpenProject()
                } label: {
                    Label(store.t("打开项目", "Open Folder"), systemImage: "folder.badge.plus")
                }

                languageMenu

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label(store.t("设置与密钥", "Settings & Keys"), systemImage: "key.fill")
                }

                if store.selectedSection == .review {
                    Button {
                        withAnimation(.snappy) {
                            store.showInspector.toggle()
                        }
                    } label: {
                        Label(store.t("检查器", "Inspector"), systemImage: "sidebar.trailing")
                    }
                    .help(store.t("显示或隐藏右侧单帧检查器", "Toggle Frame Inspector"))
                }
            }
        }
    }

    @ViewBuilder
    private var floatingToastOverlay: some View {
        if let err = store.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.callout)
                    .lineLimit(2)
                Button {
                    withAnimation(.snappy) { store.errorMessage = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .studioGlassCapsule(tint: .red.opacity(0.18))
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let banner = store.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(banner)
                    .font(.callout)
                    .lineLimit(1)
                Button {
                    withAnimation(.snappy) { store.statusBanner = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .studioGlassCapsule()
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var welcomeView: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.10),
                    Color.clear,
                    Color.indigo.opacity(0.08),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 30) {
                HStack {
                    Spacer()
                    languageMenu
                        .studioSecondaryButton()
                }
                .padding(.horizontal, 12)

                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    Image(systemName: "sun.and.horizon.fill")
                        .font(.system(size: 54))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.tint)
                    Text(store.t("动态叙事壁纸工作台", "Dynamic Story Wallpaper"))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                    Text(store.t(
                        "BYOK 开源 macOS 原生 24 小时动态壁纸工作台 · 支持人类审片与 AI Agent 无缝接力",
                        "BYOK macOS native 24-hour dynamic wallpaper studio for humans and AI agents"
                    ))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 580)
                }

                HStack(spacing: 16) {
                    welcomeCard(
                        title: store.t("新建光影线项目", "New Lighting Project"),
                        subtitle: store.t(
                            "4~8 张对齐关键帧 + Linear RGB 线性光自动补帧，零重影呈现 24 小时丝滑日夜演变。",
                            "4–8 aligned keyframes + Linear RGB interpolation for smooth 24h lighting transitions."
                        ),
                        icon: "sun.max.fill",
                        tint: .orange
                    ) {
                        store.promptCreateNewProject(mode: .lighting)
                    }

                    welcomeCard(
                        title: store.t("新建漫画线项目", "New Comic Project"),
                        subtitle: store.t(
                            "8~24 幕独立剧情分镜，严格禁止像素混叠，按 24 小时作息切幕讲述连环画故事。",
                            "8–24 independent story panels switched on schedule with zero pixel ghosting."
                        ),
                        icon: "book.pages.fill",
                        tint: .indigo
                    ) {
                        store.promptCreateNewProject(mode: .comic)
                    }

                    welcomeCard(
                        title: store.t("打开已有项目目录", "Open Existing Folder"),
                        subtitle: store.t(
                            "直接打开透明项目文件夹（含外部 AI Agent 通过 dsw 生成的项目）进入审片工作台。",
                            "Open any transparent project folder created by you or your AI agent via dsw."
                        ),
                        icon: "folder.fill",
                        tint: .blue
                    ) {
                        store.promptOpenProject()
                    }
                }
                .frame(maxWidth: 880)

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label(store.t("配置 BYOK API 密钥（macOS 钥匙串）", "Configure BYOK API Keys (macOS Keychain)"), systemImage: "key.fill")
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                .studioSecondaryButton()
                .controlSize(.large)

                Spacer(minLength: 0)
            }
            .padding(28)
        }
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
        .help(store.t("切换界面语言（跟随系统 / 简体中文 / English）", "Switch UI Language"))
    }

    private func welcomeCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 162, alignment: .topLeading)
            .padding(18)
            .studioGlassSurface(cornerRadius: 20, interactive: true)
        }
        .buttonStyle(.plain)
    }
}
