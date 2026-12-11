import DynamicStoryCore
import SwiftUI

struct ExportCenterView: View {
    @Bindable var store: WorkspaceStore
    @State private var autoAlignOnPack: Bool = true

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section("Pre-Export Checks") {
                    if let report = store.validationReport {
                        LabeledContent("Recipe Validation") {
                            Text(report.isValid ? "Valid (\(report.existingFrameFiles ?? 0)/\(report.keyframeCount) frames ready)" : "Has Errors")
                                .foregroundStyle(report.isValid ? .green : .red)
                        }
                        ForEach(Array(report.issues.enumerated()), id: \.offset) { _, issue in
                            HStack(alignment: .top) {
                                Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(issue.severity == .error ? .red : .orange)
                                Text("\(issue.fieldPath): \(issue.message)")
                                    .font(.caption)
                            }
                        }
                    }

                    if recipe.mode == .lighting {
                        Toggle("Auto-align small rigid shifts (1–6px) before blending", isOn: $autoAlignOnPack)
                    }

                    HStack {
                        Button("Run QA Check") {
                            store.runQA(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .disabled(store.isBusy)

                        Button("Export Native .heic Wallpaper") {
                            store.packHEIC(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)
                    }
                }

                if let result = store.lastPackResult {
                    Section("Exported HEIC & apple_desktop:h24 Verification") {
                        LabeledContent("Output File", value: result.outputPath)
                        LabeledContent("Resolution", value: "\(result.width) × \(result.height)")
                        LabeledContent("Frames", value: "\(result.frameCount) (\(result.mode.rawValue))")
                        LabeledContent("File Size", value: String(format: "%.2f MB", Double(result.fileSizeBytes) / (1024.0 * 1024.0)))
                        if let h24 = result.inspection.h24 {
                            LabeledContent("h24 Metadata") {
                                Text("Verified (light=#\(h24.lightFrameIndex), dark=#\(h24.darkFrameIndex), \(h24.timeEntries.count) schedule entries)")
                                    .foregroundStyle(.green)
                            }
                        }

                        Button {
                            store.revealInFinder(path: result.outputPath)
                        } label: {
                            Label("Reveal .heic in Finder", systemImage: "magnifyingglass")
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Section("How to Apply in macOS (Zero-Permission Export Boundary)") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("1. Click \"Reveal .heic in Finder\" above and keep the file in a permanent location (such as ~/Pictures/DynamicWallpapers/).")
                            Text("2. Open macOS System Settings -> Wallpaper -> Add Photo / Choose from Finder.")
                            Text("3. Select the exported .heic and ensure the mode is set to \"Dynamic\".")
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }

                Section("Share Clean Community Recipe") {
                    Text("Exports a few-KB project.json with your schedule, style bible, and storyboard — stripped of local image paths and containing zero API keys.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Export Shareable project.json...") {
                        store.exportCleanRecipe()
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
