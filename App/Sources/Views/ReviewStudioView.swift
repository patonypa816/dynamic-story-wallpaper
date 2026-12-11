import DynamicStoryCore
import SwiftUI

struct ReviewStudioView: View {
    @Bindable var store: WorkspaceStore

    private var activeFrame: KeyframeSpec? {
        guard let recipe = store.recipe else { return nil }
        if let selected = store.selectedFrameID,
           let match = recipe.keyframes.first(where: { $0.id == selected }) {
            return match
        }
        return store.activeKeyframeAtCurrentTime ?? recipe.keyframes.first
    }

    var body: some View {
        if let recipe = store.recipe {
            VStack(spacing: 14) {
                // Darkroom 16:9 Canvas with floating Liquid Glass top HUD
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.86))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
                        )

                    if let frame = activeFrame, let nsImg = store.frameImages[frame.id] {
                        Image(nsImage: nsImg)
                            .resizable()
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay {
                                if store.showSafeAreaOverlay {
                                    SafeAreaOverlayView(language: store.appLanguage)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(10)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 42))
                                .foregroundStyle(.secondary)
                            Text(store.t(
                                "关键帧「\(activeFrame?.id ?? "-")」尚未生成或导入画面",
                                "No image rendered for '\(activeFrame?.id ?? "-")' yet"
                            ))
                            .foregroundStyle(.secondary)
                            if let id = activeFrame?.id {
                                HStack(spacing: 10) {
                                    Button(store.t("AI 生成此帧", "Generate Frame")) {
                                        store.generateFrames(targetFrameID: id)
                                    }
                                    .studioPrimaryButton()

                                    Button(store.t("导入本地图片...", "Import Local Image...")) {
                                        store.importFrameImage(for: id)
                                    }
                                    .studioSecondaryButton()
                                }
                            }
                        }
                    }

                    // Top Floating Glass Control Bar
                    VStack {
                        HStack(spacing: 10) {
                            Toggle(isOn: $store.showSafeAreaOverlay) {
                                Label(
                                    store.t("安全区与 16:10 辅助线", "Safe Area & 16:10"),
                                    systemImage: "viewfinder"
                                )
                                .font(.callout.weight(.medium))
                            }
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Divider()
                                .frame(height: 16)

                            Button {
                                store.runQA(autoAlign: false)
                            } label: {
                                Label(store.t("对齐质检", "Run QA"), systemImage: "checkmark.shield")
                                    .font(.callout)
                            }
                            .studioSecondaryButton()
                            .controlSize(.small)
                            .disabled(store.isBusy)

                            if recipe.mode == .lighting {
                                Button {
                                    store.runQA(autoAlign: true)
                                } label: {
                                    Label(store.t("自动微调对齐", "Auto-Align"), systemImage: "wand.and.stars")
                                        .font(.callout)
                                }
                                .studioSecondaryButton()
                                .controlSize(.small)
                                .disabled(store.isBusy)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .studioGlassCapsule()
                        .shadow(color: .black.opacity(0.24), radius: 14, y: 4)
                        .padding(.top, 18)

                        Spacer()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Floating Liquid Glass 24-Hour Timeline Deck & Filmstrip
                VStack(spacing: 12) {
                    HStack(spacing: 14) {
                        Button {
                            store.toggleTimelinePlayback()
                        } label: {
                            Image(systemName: store.isPlayingTimeline ? "pause.fill" : "play.fill")
                                .font(.body.weight(.semibold))
                                .frame(width: 28, height: 22)
                        }
                        .studioPrimaryButton()
                        .help(store.t("6 秒快进预览 24 小时节奏", "Play 24h cycle in 6 seconds"))

                        let tod = TimeOfDay(minutesSinceMidnight: Int(store.currentMinute.rounded()))
                        Text(tod.formatted)
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 72, alignment: .leading)

                        Slider(value: $store.currentMinute, in: 0...1439) { _ in
                            if let active = store.activeKeyframeAtCurrentTime {
                                store.selectedFrameID = active.id
                            }
                        }

                        if let frame = activeFrame {
                            Text(frame.id)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.quaternary.opacity(0.6), in: Capsule())
                        }
                    }

                    // Filmstrip with real thumbnails and QA status indicators
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(recipe.keyframes.sorted(by: { $0.time < $1.time })) { kf in
                                let isSelected = (activeFrame?.id == kf.id)
                                let qaStatus = store.qaReport?.frames.first(where: { $0.frameID == kf.id })?.status
                                Button {
                                    store.stopTimelinePlayback()
                                    store.selectedFrameID = kf.id
                                    store.currentMinute = Double(kf.time.minutesSinceMidnight)
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ZStack(alignment: .topTrailing) {
                                            if let thumb = store.frameImages[kf.id] {
                                                Image(nsImage: thumb)
                                                    .resizable()
                                                    .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                                    .frame(width: 112, height: 63)
                                                    .clipped()
                                            } else {
                                                Rectangle()
                                                    .fill(.quaternary.opacity(0.6))
                                                    .frame(width: 112, height: 63)
                                                    .overlay {
                                                        Image(systemName: "photo")
                                                            .foregroundStyle(.secondary)
                                                    }
                                            }

                                            Circle()
                                                .fill(statusColor(qaStatus, hasImage: store.frameImages[kf.id] != nil))
                                                .frame(width: 9, height: 9)
                                                .overlay(Circle().stroke(.black.opacity(0.45), lineWidth: 1))
                                                .padding(5)
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isSelected ? 2 : 1)
                                        )

                                        HStack(spacing: 4) {
                                            Text(kf.time.formatted)
                                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                            Text(kf.id)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                .padding(14)
                .studioGlassSurface(cornerRadius: 20)
            }
            .padding(16)
            .inspector(isPresented: $store.showInspector) {
                frameInspector(recipe: recipe)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 380)
            }
        }
    }

    @ViewBuilder
    private func frameInspector(recipe: Recipe) -> some View {
        if let frame = activeFrame,
           let frameIdx = recipe.keyframes.firstIndex(where: { $0.id == frame.id }) {
            Form {
                Section {
                    LabeledContent(store.t("帧标识", "Frame ID")) {
                        Text(frame.id)
                            .font(.system(.body, design: .monospaced))
                    }
                    LabeledContent(store.t("时间点", "Timestamp")) {
                        Text(frame.time.formatted)
                            .font(.system(.body, design: .monospaced))
                    }

                    if let qa = store.qaReport?.frames.first(where: { $0.frameID == frame.id }) {
                        LabeledContent(store.t("对齐质检", "QA Status")) {
                            Text(store.qaStatusLabel(qa.status))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(statusColor(qa.status, hasImage: true).opacity(0.18), in: Capsule())
                                .foregroundStyle(statusColor(qa.status, hasImage: true))
                        }
                        if qa.frameID == store.qaReport?.anchorFrameID {
                            Text(store.t("基准母图（其余关键帧以此帧为对齐基准）", "Anchor reference frame for alignment QA."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if qa.status == .passed || qa.status == .autoAligned || qa.status == .needsAutoAlign {
                            Text(store.t(
                                String(format: "边缘位移 %.1f px · 结构相似度 %.0f%%", qa.offsetMagnitude, qa.edgeSimilarity * 100),
                                String(format: "Offset %.1f px · Edge similarity %.0f%%", qa.offsetMagnitude, qa.edgeSimilarity * 100)
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text(qa.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(store.t("帧信息", "Frame Info"))
                }

                Section {
                    Picker(store.t("参考策略", "Reference"), selection: Binding(
                        get: { store.recipe?.keyframes[frameIdx].reference ?? .anchor },
                        set: { store.recipe?.keyframes[frameIdx].reference = $0 }
                    )) {
                        Text(store.t("仅参考母图", "Anchor Only")).tag(ReferenceStrategy.anchor)
                        Text(store.t("母图 + 上一帧", "Anchor + Previous")).tag(ReferenceStrategy.anchorAndPrevious)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.t("单帧提示词覆盖", "Prompt Override"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "",
                            text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].promptOverride ?? "" },
                                set: { store.recipe?.keyframes[frameIdx].promptOverride = $0.isEmpty ? nil : $0 }
                            ),
                            prompt: Text(store.t("留空则按画风圣经自动拼接...", "Leave empty to compose automatically...")),
                            axis: .vertical
                        )
                        .lineLimit(3...6)
                        .studioFormInputField(width: nil)
                    }

                    HStack(spacing: 8) {
                        Button(store.t("单帧重绘", "Regenerate")) {
                            store.generateFrames(targetFrameID: frame.id)
                        }
                        .studioPrimaryButton()
                        .controlSize(.small)
                        .disabled(store.isBusy)

                        Button(store.t("替换本地图...", "Replace...")) {
                            store.importFrameImage(for: frame.id)
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                } header: {
                    Text(store.t("局部返工", "Single-Frame Rework"))
                }

                Section {
                    let versions = store.historyByFrame[frame.id] ?? []
                    if versions.isEmpty {
                        Text(store.t(
                            "暂无历史候选。每次重绘或替换图片时，旧图会自动归档至此供无损回退。",
                            "No archived versions yet. Previous frames are automatically saved here before overwriting."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        ForEach(versions) { version in
                            HStack(spacing: 8) {
                                if let thumb = NSImage(contentsOf: version.url) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                        .frame(width: 58, height: 33)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                                Text(version.filename)
                                    .font(.system(.caption2, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                Button(store.t("回退", "Restore")) {
                                    store.restoreHistoryVersion(version, for: frame.id)
                                }
                                .studioSecondaryButton()
                                .controlSize(.mini)
                            }
                        }
                    }
                } header: {
                    Text(store.t("返工历史版本", "Version History"))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private func statusColor(_ status: QAStatus?, hasImage: Bool) -> Color {
        switch status {
        case .passed: return .green
        case .autoAligned, .needsAutoAlign: return .orange
        case .rejected, .missing: return .red
        case nil: return hasImage ? .blue : .gray
        }
    }
}

/// Native SwiftUI overlay replicating macOS menu bar / notch, Dock, desktop icons, and 16:10 crop margins.
struct SafeAreaOverlayView: View {
    let language: AppLanguage

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let menuH = h * 0.038
            let notchW = w * 0.13
            let notchH = h * 0.045
            let dockH = h * 0.11
            let iconW = w * 0.08
            let cropInset = w * 0.05

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.red.opacity(0.20))
                    .frame(width: w, height: menuH)

                Rectangle()
                    .fill(Color.red.opacity(0.40))
                    .frame(width: notchW, height: notchH)
                    .offset(x: (w - notchW) / 2.0, y: 0)

                Rectangle()
                    .fill(Color.orange.opacity(0.20))
                    .frame(width: w, height: dockH)
                    .offset(x: 0, y: h - dockH)

                Rectangle()
                    .fill(Color.cyan.opacity(0.13))
                    .frame(width: iconW, height: max(0, h - menuH - dockH))
                    .offset(x: w - iconW, y: menuH)

                Rectangle()
                    .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: max(0, w - cropInset * 2), height: h)
                    .offset(x: cropInset, y: 0)

                Rectangle()
                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                    .frame(width: max(0, w - cropInset - max(cropInset, iconW)), height: max(0, h - menuH - dockH))
                    .offset(x: cropInset, y: menuH)

                Text(language.t("顶部菜单栏 / 刘海区", "Menu Bar / Notch"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.58), in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: menuH + 6)

                Text(language.t("底部 Dock 安全留白", "Dock Safe Margin"))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.58), in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: h - dockH - 26)
            }
        }
        .allowsHitTesting(false)
    }
}
