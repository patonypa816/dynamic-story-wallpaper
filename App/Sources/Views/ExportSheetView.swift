import DynamicStoryCore
import SwiftUI

struct ExportSheetView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var autoAlignOnPack: Bool = true

    var body: some View {
        NavigationStack {
            if let recipe = store.recipe {
                Form {
                    if store.isBusy {
                        Section {
                            HStack(spacing: 12) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(store.busyMessage.isEmpty ? store.t("正在合成动态壁纸...", "Building wallpaper...") : store.busyMessage)
                                    .font(.callout.weight(.medium))
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }
                    } else if let err = store.errorMessage {
                        Section {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                Text(err)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                        }
                    }

                    Section {
                        LabeledContent(store.t("壁纸名称", "Wallpaper"), value: recipe.title)
                        LabeledContent(store.t("变化方式", "Style"), value: store.modeLabel(recipe.mode))
                        LabeledContent(store.t("切换依据", "Trigger"), value: store.driverLabel(recipe.schedule.effectiveDriver))

                        if let report = store.validationReport, !report.isValid {
                            ForEach(report.issues.filter { $0.severity == .error }, id: \.self) { issue in
                                Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            }
                        } else if let report = store.validationReport {
                            LabeledContent(store.t("画面准备度", "Readiness")) {
                                Label(
                                    store.missingFrameCount == 0
                                        ? store.t("全部 \(report.keyframeCount) 幕已就绪", "All \(report.keyframeCount) moments ready")
                                        : store.t("还差 \(store.missingFrameCount) 张画面", "\(store.missingFrameCount) image(s) missing"),
                                    systemImage: (store.missingFrameCount == 0) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                )
                                .foregroundStyle((store.missingFrameCount == 0) ? .green : .orange)
                            }
                        }

                        if recipe.mode == .lighting {
                            Toggle(
                                store.t("导出前自动校准微小画面偏移", "Auto-align minor shifts before exporting"),
                                isOn: $autoAlignOnPack
                            )
                        }
                    } header: {
                        Text(store.t("导出确认", "Summary"))
                    } footer: {
                        Text(store.t("导出为 macOS 原生动态壁纸文件（.heic），设为桌面后完全由系统原生驱动，零后台耗电。", "Exports a native macOS dynamic wallpaper (.heic) with zero background processes and zero battery drain."))
                    }

                    if !store.sortedKeyframes.isEmpty {
                        Section {
                            StaticCoversPreviewGrid(store: store)
                        } header: {
                            Text(store.t("静态外观与访达封面", "Static & Finder Covers"))
                        } footer: {
                            Text(store.t(
                                "仅当系统设为「浅色(静态)」「深色(静态)」或访达显示文件图标时展示这两张图，不影响全天动态切换。",
                                "Only shown when macOS uses Light/Dark Still mode or for Finder thumbnails; does not affect dynamic playback."
                            ))
                        }
                    }

                    if let result = store.lastPackResult, store.errorMessage == nil {
                        Section {
                            LabeledContent(store.t("文件名", "File")) {
                                Text(URL(fileURLWithPath: result.outputPath).lastPathComponent)
                                    .font(.system(.body, design: .monospaced))
                            }
                            LabeledContent(store.t("清晰度与大小", "Resolution & Size")) {
                                Text(String(format: "%d × %d · %.1f MB", result.width, result.height, Double(result.fileSizeBytes) / (1024.0 * 1024.0)))
                                    .monospacedDigit()
                            }
                            LabeledContent(store.t("动态驱动协议", "Dynamic Driver")) {
                                if result.inspection.solar != nil {
                                    Text(store.t("随日出日落（文件校验通过）", "Sunrise & Sunset (File Verified)"))
                                        .foregroundStyle(.green)
                                } else if result.inspection.h24 != nil {
                                    Text(store.t("24 小时时钟（文件校验通过）", "24-Hour Clock (File Verified)"))
                                        .foregroundStyle(.green)
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    store.revealInFinder(path: result.outputPath)
                                } label: {
                                    Label(store.t("在访达中查看", "Reveal in Finder"), systemImage: "magnifyingglass")
                                        .frame(maxWidth: .infinity)
                                }
                                .studioPrimaryButton()

                                Button {
                                    store.openSystemWallpaperSettings()
                                } label: {
                                    Label(store.t("打开墙纸设置", "Wallpaper Settings"), systemImage: "display")
                                        .frame(maxWidth: .infinity)
                                }
                                .studioSecondaryButton()
                            }
                        } header: {
                            Text(store.t("导出成功", "Export Complete"))
                        }

                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(store.t("1. 建议将导出的 .heic 移至固定文件夹（如「图片」目录），避免以后清理临时文件导致壁纸失效。", "1. Move the .heic to a permanent folder (such as Pictures) so macOS won't lose track of it."))
                                Text(store.t("2. 点击上方「打开墙纸设置」，选择「添加照片 / 从访达选取」。", "2. Click 'Wallpaper Settings' above, then choose Add Photo."))
                                Text(store.t("3. 选中该文件并确认显示模式为「动态」即可生效。", "3. Select the .heic file and keep it set to Dynamic."))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } header: {
                            Text(store.t("设为桌面只需 3 步", "Apply in 3 Steps"))
                        }
                    }

                    Section {
                        LabeledContent(store.t("分享文字配方", "Share Recipe")) {
                            Button(store.t("导出不含图片与密钥的配方...", "Export Clean Recipe...")) {
                                store.exportCleanRecipe()
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                        }
                    } header: {
                        Text(store.t("分享给朋友", "Share"))
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .navigationTitle(store.t("导出动态壁纸", "Export Wallpaper"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(store.t("关闭", "Close")) { dismiss() }
                            .studioSecondaryButton()
                            .controlSize(.small)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(store.t("开始导出", "Export .heic")) {
                            store.packHEIC(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                        }
                        .studioPrimaryButton()
                        .controlSize(.small)
                        .disabled(store.isBusy || store.isGeneratingFrames || store.missingFrameCount > 0
                                  || store.validationReport?.isValid != true)
                    }
                }
            }
        }
    }
}
