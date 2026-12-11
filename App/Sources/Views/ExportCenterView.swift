import DynamicStoryCore
import SwiftUI

struct ExportCenterView: View {
    @Bindable var store: WorkspaceStore
    @State private var autoAlignOnPack: Bool = true

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section(store.t("导出前质检与封装", "Pre-Export Checks")) {
                    if let report = store.validationReport {
                        LabeledContent(store.t("配方 Schema 校验", "Recipe Validation")) {
                            Text(report.isValid
                                 ? store.t("通过（\(report.existingFrameFiles ?? 0)/\(report.keyframeCount) 帧画面已就绪）", "Valid (\(report.existingFrameFiles ?? 0)/\(report.keyframeCount) frames ready)")
                                 : store.t("存在错误，请先修复", "Has Errors"))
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
                        Toggle(
                            store.t("补帧前自动微调微小纯平移偏移（1~6px）", "Auto-align small rigid shifts (1–6px) before blending"),
                            isOn: $autoAlignOnPack
                        )
                    }

                    HStack {
                        Button(store.t("运行质检", "Run QA Check")) {
                            store.runQA(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .disabled(store.isBusy)

                        Button(store.t("一键导出原生 .heic 动态壁纸", "Export Native .heic Wallpaper")) {
                            store.packHEIC(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)
                    }
                }

                if let result = store.lastPackResult {
                    Section(store.t("导出成品与 apple_desktop:h24 自检报告", "Exported HEIC & apple_desktop:h24 Verification")) {
                        LabeledContent(store.t("输出文件路径", "Output File"), value: result.outputPath)
                        LabeledContent(store.t("分辨率", "Resolution"), value: "\(result.width) × \(result.height)")
                        LabeledContent(store.t("总帧数与模式", "Frames"), value: "\(result.frameCount) (\(store.modeLabel(result.mode)))")
                        LabeledContent(store.t("文件体积", "File Size"), value: String(format: "%.2f MB", Double(result.fileSizeBytes) / (1024.0 * 1024.0)))
                        if let h24 = result.inspection.h24 {
                            LabeledContent(store.t("h24 元数据校验", "h24 Metadata")) {
                                Text(store.t(
                                    "校验通过（浅色=#\(h24.lightFrameIndex)，深色=#\(h24.darkFrameIndex)，共 \(h24.timeEntries.count) 条时间表）",
                                    "Verified (light=#\(h24.lightFrameIndex), dark=#\(h24.darkFrameIndex), \(h24.timeEntries.count) schedule entries)"
                                ))
                                .foregroundStyle(.green)
                            }
                        }

                        Button {
                            store.revealInFinder(path: result.outputPath)
                        } label: {
                            Label(store.t("在访达中显示 .heic", "Reveal .heic in Finder"), systemImage: "magnifyingglass")
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Section(store.t("如何在 macOS 中设为动态壁纸（零系统权限安全边界）", "How to Apply in macOS (Zero-Permission Export Boundary)")) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.t(
                                "1. 点击上方「在访达中显示 .heic」，建议将成品移动到固定存放目录（如 ~/Pictures/DynamicWallpapers/），避免清理临时目录导致壁纸失效。",
                                "1. Click \"Reveal .heic in Finder\" above and keep the file in a permanent location (such as ~/Pictures/DynamicWallpapers/)."
                            ))
                            Text(store.t(
                                "2. 打开 macOS「系统设置 → 墙纸」，点击「添加照片 / 从访达选取」。",
                                "2. Open macOS System Settings -> Wallpaper -> Add Photo / Choose from Finder."
                            ))
                            Text(store.t(
                                "3. 选中导出的 .heic 文件，并确认下拉模式为「动态」即可生效（零后台进程、零额外耗电）。",
                                "3. Select the exported .heic and ensure the mode is set to \"Dynamic\"."
                            ))
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }

                Section(store.t("分享纯净社区配方（project.json）", "Share Clean Community Recipe")) {
                    Text(store.t(
                        "导出仅几 KB 的纯净 project.json 配方文件（保留作息、画风圣经与分镜表，自动剥离本地图片路径且零 API Key），方便上传 GitHub 让社区一键复现。",
                        "Exports a few-KB project.json with your schedule, style bible, and storyboard — stripped of local image paths and containing zero API keys."
                    ))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Button(store.t("导出纯净 project.json 配方...", "Export Shareable project.json...")) {
                        store.exportCleanRecipe()
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
