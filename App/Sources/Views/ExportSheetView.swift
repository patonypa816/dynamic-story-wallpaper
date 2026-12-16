import DynamicStoryCore
import SwiftUI

struct ExportSheetView: View {
    @Bindable var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var autoAlignOnPack = true
    @State private var fitConfirmation = false

    private var canExport: Bool {
        guard !store.isBusy, !store.isGeneratingFrames, store.canvas?.isComplete == true,
              store.validationReport?.isValid == true else { return false }
        guard let qa = store.qaReport, !qa.passed else { return true }
        return qa.missingCount == 0 && qa.rejectedCount == 0 && qa.needsAutoAlignCount > 0 && autoAlignOnPack
    }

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

                    if let result = store.lastPackResult, store.errorMessage == nil {
                        Section {
                            Label(store.t("已写入并回读 \(result.frameCount) 帧", "Wrote and verified \(result.frameCount) frames"),
                                  systemImage: "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(.green)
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
                    } else {
                        summary(recipe)
                    }

                    Section {
                        LabeledContent(store.t("分享文字配方", "Share Recipe")) {
                            Button(store.t("导出不含图片与密钥的配方...", "Export Clean Recipe...")) {
                                store.exportCleanRecipe()
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                            .disabled(store.isBusy)
                        }
                    } header: {
                        Text(store.t("分享给朋友", "Share"))
                    } footer: {
                        Text(store.t("仅导出文字和排程，不含服务配置和图片路径。分享前请检查分镜中的私人信息。",
                                     "Exports text and schedules without service settings or image paths. Review your text for private information."))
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
                            .disabled(store.isBusy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if store.lastPackResult == nil {
                            Button(store.t("开始导出", "Export .heic")) {
                                store.packHEIC(autoAlign: autoAlignOnPack && recipe.mode == .lighting)
                            }
                            .studioPrimaryButton()
                            .controlSize(.small)
                            .disabled(!canExport)
                        }
                    }
                }
                .interactiveDismissDisabled(store.isBusy)
                .alert(store.t("统一画面尺寸？", "Fit images to the canvas?"), isPresented: $fitConfirmation) {
                    Button(store.t("取消", "Cancel"), role: .cancel) {}
                    Button(store.t("保留原图并统一尺寸", "Archive and Fit")) {
                        if let canvas = store.canvas { store.fitCanvas(canvas) }
                    }
                } message: {
                    if let canvas = store.canvas, let size = canvas.size {
                        Text(store.t("将 \(canvas.conflicts.joined(separator: "、")) 等比缩放并居中裁切至 \(size)。边缘可能被裁去，原图留在历史记录中。",
                                     "Scale and center-crop \(canvas.conflicts.joined(separator: ", ")) to \(size). Edges may be trimmed. Originals stay in History."))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ recipe: Recipe) -> some View {
        Section {
            LabeledContent(store.t("壁纸名称", "Wallpaper"), value: recipe.title)
            LabeledContent(store.t("变化方式", "Style"), value: store.modeLabel(recipe.mode))
            LabeledContent(store.t("切换依据", "Trigger"), value: store.driverLabel(recipe.schedule.effectiveDriver))
            if let report = store.validationReport, !report.isValid {
                ForEach(report.issues.filter { $0.severity == .error }, id: \.self) { issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            if let canvas = store.canvas {
                if let size = canvas.size {
                    LabeledContent(store.t("画布尺寸", "Canvas"), value: size.description)
                }
                if canvas.isComplete {
                    Label(store.t("已核对 \(recipe.keyframes.count) 幕尺寸", "Checked sizes of \(recipe.keyframes.count) scenes"),
                          systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    canvasIssues(canvas)
                }
                if recipe.mode == .lighting && canvas.isComplete {
                    alignment
                }
            }
        } header: {
            Text(store.t("导出确认", "Summary"))
        } footer: {
            Text(store.t("导出原生 .heic 文件。设为桌面后由 macOS 切换，可退出本应用。", "Export a native .heic file. Once applied, macOS handles transitions with the app closed."))
        }

        if !store.sortedKeyframes.isEmpty {
            Section {
                StaticCoversPreviewGrid(store: store).disabled(store.isBusy)
            } header: {
                Text(store.t("静态外观与访达封面", "Static & Finder Covers"))
            } footer: {
                Text(store.t("仅用于浅色或深色静态外观与文件封面，不改变全天排程。",
                             "These covers apply to Light and Dark stills and Finder thumbnails. The schedule stays unchanged."))
            }
        }
    }

    @ViewBuilder
    private func canvasIssues(_ canvas: FrameCanvas) -> some View {
        ForEach(canvas.missing, id: \.self) { id in
            issueRow(id, store.t("缺少图片", "Missing image"))
        }
        ForEach(canvas.unreadable, id: \.self) { id in
            issueRow(id, store.t("无法读取，请替换图片", "Unreadable. Replace this image."))
        }
        ForEach(canvas.conflicts, id: \.self) { id in
            if let actual = canvas.dimensions[id], let size = canvas.size {
                issueRow(id, "\(actual) → \(size)")
            }
        }
        if !canvas.conflicts.isEmpty && canvas.unreadable.isEmpty {
            Button(store.t("统一 \(canvas.conflicts.count) 幕的尺寸…", "Fit \(canvas.conflicts.count) mismatched image(s)…")) {
                fitConfirmation = true
            }
            .disabled(store.isBusy)
        }
    }

    private func issueRow(_ id: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if let frame = store.sortedKeyframes.first(where: { $0.id == id }) {
                Text("\(frame.time.formatted) · \(id)").monospacedDigit()
                Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(store.t("查看", "Review")) {
                    store.selectFrame(frame)
                    store.inspectorTab = .frame
                    store.showInspector = true
                    dismiss()
                }
                .disabled(store.isBusy)
            }
        }
    }

    @ViewBuilder
    private var alignment: some View {
        if let report = store.qaReport {
            if report.passed {
                Label(store.t("已通过对齐检查", "Alignment check passed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                ForEach(report.frames.filter { $0.status == .rejected || $0.status == .needsAutoAlign }, id: \.frameID) { frame in
                    issueRow(frame.frameID, store.humanQASummary(frame))
                }
            }
        } else {
            Text(store.t("导出时将检查对齐，过渡有重影风险时会停止。", "Export checks alignment and stops if the images risk ghosting."))
                .foregroundStyle(.secondary)
        }
        HStack {
            Toggle(store.t("导出时自动校准微小偏移", "Auto-align small shifts on export"), isOn: $autoAlignOnPack)
                .disabled(store.isBusy)
            Spacer()
            Button(store.t("检查对齐", "Check Alignment")) { store.runQA(autoAlign: false) }
                .disabled(store.isBusy || store.validationReport?.isValid != true)
        }
    }
}
