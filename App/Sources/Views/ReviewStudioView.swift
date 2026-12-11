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
            HSplitView {
                // Center: 16:9 Canvas + Safe Area Overlay + 24h Scrubber
                VStack(spacing: 14) {
                    // Top review controls
                    HStack {
                        Toggle(store.t("显示 macOS 安全区与 16:10 裁切参考线", "macOS Safe Area & 16:10 Guides"), isOn: $store.showSafeAreaOverlay)
                        Spacer()
                        Button(store.t("运行对齐质检", "Run Alignment QA")) {
                            store.runQA(autoAlign: false)
                        }
                        .disabled(store.isBusy)

                        if recipe.mode == .lighting {
                            Button(store.t("质检并自动微调对齐", "QA + Auto-Align")) {
                                store.runQA(autoAlign: true)
                            }
                            .disabled(store.isBusy)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    // Canvas viewport
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.black.opacity(0.88))

                        if let frame = activeFrame, let nsImg = store.frameImages[frame.id] {
                            Image(nsImage: nsImg)
                                .resizable()
                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                .overlay {
                                    if store.showSafeAreaOverlay {
                                        SafeAreaOverlayView(language: store.appLanguage)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.secondary)
                                Text(store.t(
                                    "关键帧「\(activeFrame?.id ?? "-")」尚未生成或导入画面",
                                    "No image rendered for '\(activeFrame?.id ?? "-")' yet"
                                ))
                                .foregroundStyle(.secondary)
                                HStack {
                                    if let id = activeFrame?.id {
                                        Button(store.t("AI 生成此帧", "Generate Frame")) {
                                            store.generateFrames(targetFrameID: id)
                                        }
                                        Button(store.t("导入本地图片...", "Import Local Image...")) {
                                            store.importFrameImage(for: id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .padding(.horizontal, 16)

                    // 24-hour Timeline Scrubber
                    VStack(spacing: 8) {
                        HStack {
                            Button {
                                store.toggleTimelinePlayback()
                            } label: {
                                Image(systemName: store.isPlayingTimeline ? "pause.fill" : "play.fill")
                                    .frame(width: 24)
                            }
                            .buttonStyle(.borderedProminent)
                            .help(store.t("6 秒快进预览 24 小时节奏", "Play 24h cycle in 6 seconds"))

                            let tod = TimeOfDay(minutesSinceMidnight: Int(store.currentMinute.rounded()))
                            Text(tod.formatted)
                                .font(.system(.title2, design: .monospaced).bold())
                                .frame(width: 78, alignment: .leading)

                            Slider(value: $store.currentMinute, in: 0...1439) { _ in
                                if let active = store.activeKeyframeAtCurrentTime {
                                    store.selectedFrameID = active.id
                                }
                            }
                        }

                        // Keyframe pills along the strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recipe.keyframes.sorted(by: { $0.time < $1.time })) { kf in
                                    let isSelected = (activeFrame?.id == kf.id)
                                    let qaStatus = store.qaReport?.frames.first(where: { $0.frameID == kf.id })?.status
                                    Button {
                                        store.stopTimelinePlayback()
                                        store.selectedFrameID = kf.id
                                        store.currentMinute = Double(kf.time.minutesSinceMidnight)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(statusColor(qaStatus, hasImage: store.frameImages[kf.id] != nil))
                                                .frame(width: 8, height: 8)
                                            Text("\(kf.time.formatted) \(kf.id)")
                                                .font(.system(.caption, design: .monospaced))
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                    .padding([.horizontal, .bottom], 16)
                }
                .frame(minWidth: 560)

                // Right Inspector: QA Diagnostics, Single-Frame Rework & History
                if let frame = activeFrame,
                   let frameIdx = recipe.keyframes.firstIndex(where: { $0.id == frame.id }) {
                    Form {
                        Section(store.t("当前选中帧：\(frame.id)（\(frame.time.formatted)）", "Selected Frame: \(frame.id) (\(frame.time.formatted))")) {
                            if let qa = store.qaReport?.frames.first(where: { $0.frameID == frame.id }) {
                                LabeledContent(store.t("质检状态", "QA Status")) {
                                    Text(store.qaStatusLabel(qa.status))
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(statusColor(qa.status, hasImage: true).opacity(0.2), in: Capsule())
                                }
                                Text(qa.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Picker(store.t("参考图策略", "Reference Strategy"), selection: Binding(
                                get: { store.recipe?.keyframes[frameIdx].reference ?? .anchor },
                                set: { store.recipe?.keyframes[frameIdx].reference = $0 }
                            )) {
                                Text(store.t("仅参考母图（防漂移）", "Anchor Only")).tag(ReferenceStrategy.anchor)
                                Text(store.t("母图 + 上一帧（连贯剧情）", "Anchor + Previous")).tag(ReferenceStrategy.anchorAndPrevious)
                            }

                            TextField(store.t("单帧提示词覆盖（留空则自动拼接）", "Prompt Override (Optional)"), text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].promptOverride ?? "" },
                                set: { store.recipe?.keyframes[frameIdx].promptOverride = $0.isEmpty ? nil : $0 }
                            ), axis: .vertical)
                            .lineLimit(3...6)

                            HStack {
                                Button(store.t("单帧重绘", "Regenerate Frame")) {
                                    store.generateFrames(targetFrameID: frame.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.isBusy)

                                Button(store.t("替换为本地图...", "Replace with File...")) {
                                    store.importFrameImage(for: frame.id)
                                }
                            }
                        }

                        Section(store.t("返工历史版本（history/\(frame.id)/）", "Rework History (`history/\(frame.id)/`)")) {
                            let versions = store.historyByFrame[frame.id] ?? []
                            if versions.isEmpty {
                                Text(store.t(
                                    "暂无历史版本。每次重绘或替换图片时，旧图会自动归档到这里方便对比回退。",
                                    "No archived versions yet. Overwriting or regenerating a frame automatically archives the previous version here."
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            } else {
                                ForEach(versions) { version in
                                    HStack {
                                        if let thumb = NSImage(contentsOf: version.url) {
                                            Image(nsImage: thumb)
                                                .resizable()
                                                .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                                .frame(width: 64, height: 36)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                        }
                                        VStack(alignment: .leading) {
                                            Text(version.filename)
                                                .font(.system(.caption, design: .monospaced))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Button(store.t("回退此版", "Restore")) {
                                            store.restoreHistoryVersion(version, for: frame.id)
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 390)
                }
            }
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
                    .fill(Color.red.opacity(0.22))
                    .frame(width: w, height: menuH)

                Rectangle()
                    .fill(Color.red.opacity(0.42))
                    .frame(width: notchW, height: notchH)
                    .offset(x: (w - notchW) / 2.0, y: 0)

                Rectangle()
                    .fill(Color.orange.opacity(0.22))
                    .frame(width: w, height: dockH)
                    .offset(x: 0, y: h - dockH)

                Rectangle()
                    .fill(Color.cyan.opacity(0.14))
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

                // Subtle corner legend badges
                Text(language.t("顶部菜单栏 / 刘海区", "Menu Bar / Notch"))
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: menuH + 6)

                Text(language.t("底部 Dock 安全留白", "Dock Safe Margin"))
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .offset(x: cropInset + 8, y: h - dockH - 26)
            }
        }
        .allowsHitTesting(false)
    }
}
