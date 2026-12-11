import AppKit
import DynamicStoryCore
import SwiftUI

struct ProjectSetupView: View {
    @Bindable var store: WorkspaceStore
    @State private var nightStartText: String = "20:00"
    @State private var nightEndText: String = "08:00"
    @State private var lightTimeText: String = "13:30"
    @State private var darkTimeText: String = "20:00"
    @State private var copiedCLIHint: Bool = false

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section("Project Basics") {
                    TextField("Project Title", text: binding(\.title))
                    Picker("Pipeline Mode", selection: Binding(
                        get: { store.recipe?.mode ?? .lighting },
                        set: { newMode in
                            guard var r = store.recipe else { return }
                            r.mode = newMode
                            if newMode == .comic {
                                r.schedule.targetFrameCount = r.keyframes.count
                            } else if r.schedule.targetFrameCount < r.keyframes.count {
                                r.schedule.targetFrameCount = max(24, r.keyframes.count)
                            }
                            store.recipe = r
                        }
                    )) {
                        Text("Lighting Mode (Linear RGB Interpolation)").tag(WallpaperMode.lighting)
                        Text("Comic Mode (Independent Panels, No Blending)").tag(WallpaperMode.comic)
                    }
                    .pickerStyle(.segmented)

                    if recipe.mode == .lighting {
                        Stepper(
                            "Target HEIC Frame Count: \(recipe.schedule.targetFrameCount)",
                            value: Binding(
                                get: { store.recipe?.schedule.targetFrameCount ?? 24 },
                                set: { store.recipe?.schedule.targetFrameCount = $0 }
                            ),
                            in: max(2, recipe.keyframes.count)...96
                        )
                    } else {
                        LabeledContent("Target HEIC Frame Count") {
                            Text("\(recipe.keyframes.count) (locked to keyframe count in comic mode)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("24-Hour Schedule & Appearance Mapping") {
                    HStack {
                        TextField("Night Start (HH:MM)", text: $nightStartText)
                        TextField("Night End (HH:MM)", text: $nightEndText)
                    }
                    HStack {
                        TextField("Light Appearance (HH:MM)", text: $lightTimeText)
                        TextField("Dark Appearance (HH:MM)", text: $darkTimeText)
                    }
                    Button("Apply Schedule Times") {
                        applyScheduleTimes()
                    }
                }

                Section("User Reference Assets (Optional Own Photo / Character Sheet)") {
                    LabeledContent("Anchor Photo / Artwork") {
                        HStack {
                            Text(recipe.references?.anchorImage ?? "None (AI generates from scratch)")
                                .foregroundStyle(.secondary)
                            Button("Import Anchor...") {
                                store.importReference(role: .anchor)
                            }
                        }
                    }

                    LabeledContent("Character / Style Sheets") {
                        HStack {
                            let count = recipe.references?.characterSheets.count ?? 0
                            Text(count == 0 ? "None" : "\(count) file(s)")
                                .foregroundStyle(.secondary)
                            Button("Add Reference...") {
                                store.importReference(role: .characterSheet)
                            }
                        }
                    }
                }

                Section("Gemini Image Model Preferences (BYOK Key stored in Keychain)") {
                    TextField("Model ID", text: Binding(
                        get: { store.recipe?.providers?.imageProvider.model ?? GeminiImageProvider.defaultModel },
                        set: { value in
                            ensureProviders()
                            store.recipe?.providers?.imageProvider.model = value
                        }
                    ))

                    Picker("API Style", selection: Binding(
                        get: { store.recipe?.providers?.imageProvider.apiStyle ?? .interactions },
                        set: { style in
                            ensureProviders()
                            store.recipe?.providers?.imageProvider.apiStyle = style
                        }
                    )) {
                        Text("Official Interactions API (/v1beta/interactions)").tag(GeminiAPIStyle.interactions)
                        Text("Classic generateContent (Proxy compatible)").tag(GeminiAPIStyle.generateContent)
                    }

                    Picker("Resolution Tier", selection: Binding(
                        get: { store.recipe?.canvas.imageSize ?? .k2 },
                        set: { store.recipe?.canvas.imageSize = $0 }
                    )) {
                        ForEach(ImageSizePreset.allCases, id: \.self) { size in
                            Text(size.rawValue).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Agent & CLI Integration (`dsw`)") {
                    Text("External AI agents and the `dsw` CLI operate on the exact same project folder and share macOS Login Keychain credentials.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    HStack {
                        Text("swift build -c release && cp .build/release/dsw /usr/local/bin/dsw")
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button(copiedCLIHint ? "Copied" : "Copy Install Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(
                                "swift build -c release && cp .build/release/dsw /usr/local/bin/dsw",
                                forType: .string
                            )
                            copiedCLIHint = true
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { syncTimeFields() }
            .onChange(of: store.workspace?.rootURL) { _, _ in syncTimeFields() }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<Recipe, T>) -> Binding<T> {
        Binding(
            get: { store.recipe![keyPath: keyPath] },
            set: { store.recipe?[keyPath: keyPath] = $0 }
        )
    }

    private func ensureProviders() {
        if store.recipe?.providers == nil {
            store.recipe?.providers = ProviderSettings()
        }
    }

    private func syncTimeFields() {
        guard let sched = store.recipe?.schedule else { return }
        nightStartText = sched.nightRange.start.formatted
        nightEndText = sched.nightRange.end.formatted
        lightTimeText = sched.lightAppearanceFrame.formatted
        darkTimeText = sched.darkAppearanceFrame.formatted
    }

    private func applyScheduleTimes() {
        do {
            let ns = try TimeOfDay(parsing: nightStartText)
            let ne = try TimeOfDay(parsing: nightEndText)
            let lf = try TimeOfDay(parsing: lightTimeText)
            let df = try TimeOfDay(parsing: darkTimeText)
            store.recipe?.schedule.nightRange = TimeRange(start: ns, end: ne)
            store.recipe?.schedule.lightAppearanceFrame = lf
            store.recipe?.schedule.darkAppearanceFrame = df
            store.saveCurrentRecipe()
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }
}
