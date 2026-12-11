import DynamicStoryCore
import SwiftUI

struct ExportCenterView: View {
    @Bindable var store: WorkspaceStore
    @State private var autoAlignOnPack: Bool = true

    var body: some View {
        if let recipe = store.recipe {
            Form {
                Section {
                    if let report = store.validationReport {
                        LabeledContent(store.t("配方校验", "Recipe Validation")) {
                            Label(
                                report.isValid
                                    ? store.t("通过（\(report.existingFrameFiles ?? 0)/\(report.keyframeCount) 帧就绪）", "Valid (\(report.existingFrameFiles ?? 0)/\(report.keyframeCount) frames ready)")
                                    : store.t("存在错误", "Has Errors"),
                                systemImage: report.isValid ? "checkmark.circle.fill" : "xmark.octagon.fill"
                            )
                            .foregroundStyle(report.isValid ? .green : .red)
                        }
                        ForEach(Array(report.issues.enumerated()), id: \.offset) { _, issue in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: issue.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(issue.severity == .error ? .red : .orange)
                                Text("\(issue.fieldPath): \(issue.message)")
                                    .font(.caption)
                            }
                        }
                    }

                    if recipe.mode == .lighting {
                        Toggle(
                            store.t("补帧前自动微调微小平移（1~6px）", "Auto-align small rigid shifts (1–6px)"),
                            isOn: $autoAlignOnPack
                        )
                    }

                    HStack(spacing: 12) {
                        Button(store.t("运行质检", "Run QA")) {
                            store.runQA(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .studioSecondaryButton()
                        .disabled(store.isBusy)

                        Button(store.t("导出原生 .heic 动态壁纸", "Export Native .heic")) {
                            store.packHEIC(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .studioPrimaryButton()
                        .disabled(store.isBusy)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(store.t("导出动态壁纸", "Export Wallpaper"))
                } footer: {
                    Text(store.t("使用 macOS 原生 ImageIO 封装 apple_desktop:h24 元数据，导出后零后台运行、零额外耗电。", "Encodes native apple_desktop:h24 metadata via macOS ImageIO for zero background processes and zero battery drain."))
                }

                if let result = store.lastPackResult {
                    Section {
                        LabeledContent(store.t("输出文件", "Output File")) {
                            Text(URL(fileURLWithPath: result.outputPath).lastPathComponent)
                                .font(.system(.body, design: .monospaced))
                        }
                        LabeledContent(store.t("分辨率", "Resolution"), value: "\(result.width) × \(result.height)")
                        LabeledContent(store.t("总帧数", "Frames"), value: "\(result.frameCount) (\(store.modeLabel(result.mode)))")
                        LabeledContent(store.t("文件体积", "File Size"), value: String(format: "%.2f MB", Double(result.fileSizeBytes) / (1024.0 * 1024.0)))
                        if let h24 = result.inspection.h24 {
                            LabeledContent(store.t("h24 元数据", "h24 Metadata")) {
                                Text(store.t(
                                    "校验通过（浅色 #\(h24.lightFrameIndex) · 深色 #\(h24.darkFrameIndex) · \(h24.timeEntries.count) 条时间表）",
                                    "Verified (light #\(h24.lightFrameIndex) · dark #\(h24.darkFrameIndex) · \(h24.timeEntries.count) entries)"
                                ))
                                .foregroundStyle(.green)
                            }
                        }

                        Button {
                            store.revealInFinder(path: result.outputPath)
                        } label: {
                            Label(store.t("在访达中显示 .heic", "Reveal in Finder"), systemImage: "magnifyingglass")
                        }
                        .studioPrimaryButton()
                    } header: {
                        Text(store.t("导出自检报告", "Verification Report"))
                    }

                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.t("1. 将 .heic 放入固定目录（如 ~/Pictures/DynamicWallpapers/），避免清理临时目录导致壁纸失效。", "1. Keep the exported .heic in a permanent folder such as ~/Pictures/DynamicWallpapers/."))
                            Text(store.t("2. 打开「系统设置 → 墙纸」，点击「添加照片 / 从访达选取」。", "2. Open System Settings -> Wallpaper -> Add Photo / Choose from Finder."))
                            Text(store.t("3. 选中该 .heic 文件并确认下拉模式为「动态」即可生效。", "3. Select the .heic file and verify the mode is set to Dynamic."))
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    } header: {
                        Text(store.t("应用指引", "How to Apply"))
                    }
                }

                Section {
                    LabeledContent(store.t("纯净配方文件", "Clean Recipe")) {
                        Button(store.t("导出 project.json...", "Export project.json...")) {
                            store.exportCleanRecipe()
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("社区分享", "Community Sharing"))
                } footer: {
                    Text(store.t("仅导出几 KB 的纯文本配方，自动剥离本地图片路径且零 API Key，方便开源分享。", "Exports a lightweight project.json with local paths stripped and zero API keys."))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}
