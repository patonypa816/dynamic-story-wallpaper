import AppKit
import DynamicStoryCore
import SwiftUI

struct ContinuityReviewSheet: View {
    @Bindable var store: WorkspaceStore
    let onRework: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFrameID: String?
    @State private var showsAnchor = false
    @State private var anchorImage: NSImage?

    var body: some View {
        let frames = store.sortedKeyframes
        let selectedID = selectedFrameID ?? store.selectedFrameID
        let index = frames.firstIndex { $0.id == selectedID } ?? 0

        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(store.t("连续性审片", "Continuity Review"))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                if !frames.isEmpty {
                    Picker(store.t("对照画面", "Compare with"), selection: $showsAnchor) {
                        Text(store.t("上一幕", "Previous")).tag(false)
                        Text(store.t("母图", "Anchor")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if let recipe = store.recipe, frames.indices.contains(index) {
                let current = frames[index]
                let previous = index > 0 ? frames[index - 1] : nil
                let anchorURL = store.workspace?.resolveAnchorImageURL(for: recipe)

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .top, spacing: 12) {
                                if showsAnchor {
                                    framePreview(
                                        title: store.t("母图", "Anchor"),
                                        frame: nil,
                                        image: anchorImage,
                                        emptyMessage: store.t("暂无母图", "Anchor image unavailable")
                                    )
                                    .task(id: anchorURL) {
                                        anchorImage = anchorURL.flatMap { NSImage(contentsOf: $0) }
                                    }
                                } else {
                                    framePreview(
                                        title: store.t("上一幕", "Previous Moment"),
                                        frame: previous,
                                        image: previous.flatMap { store.frameImages[$0.id] },
                                        emptyMessage: previous == nil
                                            ? store.t("这是第一幕", "This is the first moment")
                                            : store.t("缺少画面", "Image missing")
                                    )
                                }

                                framePreview(
                                    title: store.t("当前幕", "Current Moment"),
                                    frame: current,
                                    image: store.frameImages[current.id],
                                    emptyMessage: store.t("缺少画面", "Image missing")
                                )
                            }

                            frameStrip(frames, selection: current.id)

                            Divider()

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 16) {
                                    detail(
                                        store.t("上一幕动作", "Previous Action"),
                                        previous?.action,
                                        empty: previous == nil ? store.t("这是第一幕", "This is the first moment") : nil
                                    )
                                    detail(store.t("当前幕动作", "Current Action"), current.action)
                                }

                                Text(qaSummary(for: current, mode: recipe.mode))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top, spacing: 16) {
                                    detail(store.t("角色设定", "Character Guide"), recipe.styleBible.characterGuide)
                                    detail(store.t("场景设定", "Scene Guide"), recipe.styleBible.sceneGuide)
                                }
                                if !recipe.styleBible.lockedElements.isEmpty {
                                    detail(
                                        store.t("保持不变的元素", "Locked Elements"),
                                        recipe.styleBible.lockedElements.joined(separator: store.t("、", ", "))
                                    )
                                }
                            }
                        }
                        .padding(20)
                    }

                    Divider()

                    footer(frames, index: index)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
            } else {
                ContentUnavailableView(
                    store.t("暂无可以审片的画面", "No Moments to Review"),
                    systemImage: "rectangle.on.rectangle"
                )
                .frame(maxHeight: .infinity)
                Divider()
                HStack {
                    Spacer()
                    closeButton
                }
                .padding(16)
            }
        }
        .frame(width: 840, height: 565)
    }

    private func framePreview(title: String, frame: KeyframeSpec?, image: NSImage?, emptyMessage: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let frame {
                    if store.recipe?.schedule.effectiveDriver == .solar {
                        Text(store.solarPhaseLabel(frame.effectiveSolarPhase))
                            .lineLimit(1)
                    }
                    Text(frame.time.formatted)
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .accessibilityHidden(true)
                } else {
                    Label(emptyMessage, systemImage: "photo")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 204)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func frameStrip(_ frames: [KeyframeSpec], selection: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(frames) { frame in
                        Button {
                            selectedFrameID = frame.id
                        } label: {
                            let thumb = store.frameThumbnails[frame.id] ?? store.frameImages[frame.id]
                            VStack(spacing: 3) {
                                ZStack {
                                    if let thumb {
                                        Image(nsImage: thumb)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Image(systemName: "photo")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 52, height: 29)
                                .background(.quaternary)
                                .clipShape(RoundedRectangle(cornerRadius: 4))

                                Text(frame.time.formatted)
                                    .font(.caption2)
                                    .monospacedDigit()
                            }
                            .padding(4)
                            .background {
                                if frame.id == selection {
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(Color.accentColor.opacity(0.15))
                                        .strokeBorder(Color.accentColor, lineWidth: 1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            store.frameImages[frame.id] == nil
                                ? store.t("\(frame.time.formatted) 缺少画面", "\(frame.time.formatted), Image missing")
                                : frame.time.formatted
                        )
                        .accessibilityAddTraits(frame.id == selection ? .isSelected : [])
                        .id(frame.id)
                    }
                }
                .padding(2)
            }
            .onChange(of: selection, initial: true) {
                proxy.scrollTo(selection, anchor: .center)
            }
        }
    }

    private func detail(_ title: String, _ value: String?, empty: String? = nil) -> some View {
        let content = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(content.isEmpty ? (empty ?? store.t("尚未填写", "Not specified")) : content)
                .font(.callout)
                .foregroundStyle(content.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func qaSummary(for frame: KeyframeSpec, mode: WallpaperMode) -> String {
        guard store.frameImages[frame.id] != nil else {
            return store.t("当前幕缺少画面，绘制后可重新审片。", "The current image is missing. Review it after drawing.")
        }
        let manualReview = store.t("请对照画面核对角色、场景和动作。", "Compare the images to review characters, setting, and action.")
        guard let report = store.qaReport, report.mode == mode,
              let qa = report.frames.first(where: { $0.frameID == frame.id }), qa.status != .missing else {
            return store.t("当前幕暂无检查结果。", "No checks recorded for this moment.") + " " + manualReview
        }
        if qa.status == .rejected, let width = qa.width, let height = qa.height,
           let expectedWidth = report.expectedWidth, let expectedHeight = report.expectedHeight,
           width != expectedWidth || height != expectedHeight {
            return store.t(
                "上次检查的分辨率是 \(width)×\(height)，母图帧为 \(expectedWidth)×\(expectedHeight)。",
                "Last checked at \(width)×\(height). The anchor frame is \(expectedWidth)×\(expectedHeight)."
            )
        }
        if mode == .comic {
            let status = qa.status == .passed
                ? store.t("上次检查通过了分辨率校验。", "Resolution passed the last check.")
                : store.t("上次检查未能验证分辨率。", "The last check could not verify resolution.")
            return status + " " + manualReview
        }
        if ![.passed, .autoAligned].contains(qa.status), report.expectedWidth == nil {
            return store.t("上次检查缺少可用于对齐的母图帧。", "The last check had no anchor frame for alignment.")
        }
        return store.t("上次对齐检查 · ", "Last alignment check · ") + store.qaStatusLabel(qa.status)
    }

    private func footer(_ frames: [KeyframeSpec], index: Int) -> some View {
        let current = frames[index]
        let hasImage = store.frameImages[current.id] != nil

        return HStack(spacing: 8) {
            Button {
                selectedFrameID = frames[index - 1].id
            } label: {
                Label(store.t("上一幕", "Previous"), systemImage: "chevron.left")
            }
            .studioSecondaryButton()
            .keyboardShortcut(.leftArrow, modifiers: .option)
            .disabled(index == 0)

            Text("\(index + 1) / \(frames.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel(store.t("第 \(index + 1) 幕，共 \(frames.count) 幕", "Moment \(index + 1) of \(frames.count)"))

            Button {
                selectedFrameID = frames[index + 1].id
            } label: {
                Label(store.t("下一幕", "Next"), systemImage: "chevron.right")
            }
            .studioSecondaryButton()
            .keyboardShortcut(.rightArrow, modifiers: .option)
            .disabled(index == frames.count - 1)

            Spacer()

            closeButton

            Button(hasImage ? store.t("重画当前幕…", "Redraw This Moment…") : store.t("绘制当前幕…", "Draw This Moment…")) {
                onRework(current.id)
            }
            .studioPrimaryButton()
            .disabled(store.isBusy || store.isGeneratingFrames)
        }
        .controlSize(.regular)
    }

    private var closeButton: some View {
        Button(store.t("关闭", "Close")) { dismiss() }
            .studioSecondaryButton()
            .keyboardShortcut(.cancelAction)
    }
}
