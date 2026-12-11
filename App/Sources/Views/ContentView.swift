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
                .frame(width: 580, height: 480)
        }
    }

    private var workspaceShell: some View {
        NavigationSplitView {
            List(StudioSection.allCases, selection: $store.selectedSection) { section in
                Label(section.rawValue, systemImage: section.systemImage)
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
                        Text("\(recipe.mode.rawValue.capitalized) • \(store.frameImages.count)/\(recipe.keyframes.count) frames")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            store.revealInFinder(path: ws.rootURL.path)
                        } label: {
                            Label("Reveal Folder", systemImage: "folder")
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
                        Button("Dismiss") { store.errorMessage = nil }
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
                        Button("Dismiss") { store.statusBanner = nil }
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
                            Text(store.busyMessage.isEmpty ? "Working..." : store.busyMessage)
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
                    Label("Reload Folder", systemImage: "arrow.clockwise")
                }
                .help("Reload project.json and frames/ (syncs changes made by external AI agents)")

                Button {
                    store.saveCurrentRecipe()
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }

                Button {
                    store.promptOpenProject()
                } label: {
                    Label("Open Folder", systemImage: "folder.badge.plus")
                }

                Button {
                    store.showSettingsSheet = true
                } label: {
                    Label("API Keys", systemImage: "key.fill")
                }
            }
        }
    }

    private var welcomeView: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Image(systemName: "sun.and.horizon.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text("Dynamic Story Wallpaper")
                    .font(.largeTitle.bold())
                Text("BYOK macOS native 24-hour dynamic wallpaper studio — built for both humans and AI agents.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
            }

            HStack(spacing: 16) {
                welcomeCard(
                    title: "New Lighting Project",
                    subtitle: "4–8 aligned keyframes + Linear RGB interpolation for smooth 24h lighting transitions.",
                    icon: "sun.max.fill"
                ) {
                    store.promptCreateNewProject(mode: .lighting)
                }

                welcomeCard(
                    title: "New Comic Project",
                    subtitle: "8–24 independent story panels switched directly on schedule with zero ghosting.",
                    icon: "book.pages.fill"
                ) {
                    store.promptCreateNewProject(mode: .comic)
                }

                welcomeCard(
                    title: "Open Existing Folder",
                    subtitle: "Open any transparent project folder created by you or your AI agent via `dsw`.",
                    icon: "folder.fill"
                ) {
                    store.promptOpenProject()
                }
            }
            .frame(maxWidth: 820)

            Button {
                store.showSettingsSheet = true
            } label: {
                Label("Configure BYOK API Keys (macOS Keychain)", systemImage: "key.fill")
            }
            .buttonStyle(.bordered)
        }
        .padding(40)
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
