import DynamicStoryCore
import SwiftUI

struct StoryboardEditorView: View {
    @Bindable var store: WorkspaceStore
    @State private var ideaPrompt: String = ""
    @State private var draftFrameCount: Int = 8
    @State private var newLockedElement: String = ""

    var body: some View {
        if let recipe = store.recipe {
            HSplitView {
                // Left column: Style Bible & Storyteller LLM
                Form {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField(
                                "",
                                text: $ideaPrompt,
                                prompt: Text(store.t("输入一句话创意，自动编排 24 小时分镜...", "Describe your 24-hour theme or story...")),
                                axis: .vertical
                            )
                            .lineLimit(3...5)
                            .studioFormInputField(width: nil)

                            Stepper(
                                store.t("计划分镜数：\(draftFrameCount) 帧", "Keyframes: \(draftFrameCount)"),
                                value: $draftFrameCount,
                                in: 2...24
                            )
                            .monospacedDigit()

                            Button(store.t("调用编剧生成草案", "Generate Storyboard Draft")) {
                                store.runStoryboardGeneration(idea: ideaPrompt, frameCount: draftFrameCount)
                            }
                            .studioSecondaryButton()
                            .disabled(ideaPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)
                        }
                    } header: {
                        Text(store.t("AI 编剧助手", "Storyteller LLM"))
                    }

                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.t("统一画风", "Art Style"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(
                                "",
                                text: Binding(
                                    get: { store.recipe?.styleBible.artStyle ?? "" },
                                    set: { store.recipe?.styleBible.artStyle = $0 }
                                ),
                                prompt: Text(store.t("例如：温暖日系水彩插画...", "Art medium & texture...")),
                                axis: .vertical
                            )
                            .lineLimit(2...4)
                            .studioFormInputField(width: nil)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.t("安全区构图铁律", "Safe Area Rule"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField(
                                "",
                                text: Binding(
                                    get: { store.recipe?.styleBible.safeAreaRule ?? "" },
                                    set: { store.recipe?.styleBible.safeAreaRule = $0 }
                                ),
                                prompt: Text(store.t("避开顶部菜单栏与底部 Dock...", "Keep key subjects inside safe area...")),
                                axis: .vertical
                            )
                            .lineLimit(2...4)
                            .studioFormInputField(width: nil)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.t("锁定不变的视觉元素", "Locked Visual Elements"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(recipe.styleBible.lockedElements.enumerated()), id: \.offset) { idx, elem in
                                HStack(spacing: 8) {
                                    Text(elem)
                                        .font(.callout)
                                    Spacer()
                                    Button(role: .destructive) {
                                        store.recipe?.styleBible.lockedElements.remove(at: idx)
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.vertical, 2)
                            }
                            HStack(spacing: 8) {
                                TextField(
                                    "",
                                    text: $newLockedElement,
                                    prompt: Text(store.t("新增锁定元素...", "Add locked element..."))
                                )
                                .studioFormInputField(width: nil)
                                Button(store.t("添加", "Add")) {
                                    let trimmed = newLockedElement.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty else { return }
                                    store.recipe?.styleBible.lockedElements.append(trimmed)
                                    newLockedElement = ""
                                }
                                .studioSecondaryButton()
                                .controlSize(.small)
                            }
                        }
                    } header: {
                        Text(store.t("画风圣经", "Style Bible"))
                    }

                    Section {
                        Button(store.t("第 1 步：试拍首张母图", "Step 1: Generate Anchor Only")) {
                            store.generateFrames(anchorOnly: true)
                        }
                        .studioPrimaryButton()
                        .disabled(store.isBusy)

                        Button(store.t("第 2 步：批量生成全部关键帧", "Step 2: Generate All Keyframes")) {
                            store.generateFrames(anchorOnly: false)
                        }
                        .studioSecondaryButton()
                        .disabled(store.isBusy)
                    } header: {
                        Text(store.t("两段式出图", "Two-Stage Generation"))
                    } footer: {
                        Text(store.t("先试拍 1 张母图确认画风与安全区，满意后再批量出剩余帧，避免浪费 API 额度。", "Confirm the first anchor frame before batch generating the rest to avoid wasted API calls."))
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 420)

                // Right column: Keyframe Storyboard Cards
                VStack(spacing: 0) {
                    HStack {
                        Text(store.t("分镜关键帧（共 \(recipe.keyframes.count) 帧）", "Keyframes (\(recipe.keyframes.count))"))
                            .font(.headline)
                        Spacer()
                        Button {
                            appendKeyframe()
                        } label: {
                            Label(store.t("新增关键帧", "Add Keyframe"), systemImage: "plus")
                        }
                        .studioSecondaryButton()
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)

                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(Array(recipe.keyframes.enumerated()), id: \.element.id) { idx, kf in
                                keyframeCard(idx: idx, kf: kf, totalCount: recipe.keyframes.count)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
    }

    private func keyframeCard(idx: Int, kf: KeyframeSpec, totalCount: Int) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Thumbnail preview
            ZStack {
                if let thumb = store.frameImages[kf.id] {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(16.0 / 9.0, contentMode: .fill)
                        .frame(width: 140, height: 79)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(.quaternary.opacity(0.6))
                        .frame(width: 140, height: 79)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(0.10), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(kf.id)
                        .font(.system(.headline, design: .monospaced))

                    Text(kf.time.formatted)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(.quaternary.opacity(0.7), in: Capsule())

                    Picker(store.t("参考", "Ref"), selection: Binding(
                        get: { store.recipe?.keyframes[idx].reference ?? .anchor },
                        set: { store.recipe?.keyframes[idx].reference = $0 }
                    )) {
                        Text(store.t("仅母图", "anchor")).tag(ReferenceStrategy.anchor)
                        Text(store.t("母图+上帧", "anchor+prev")).tag(ReferenceStrategy.anchorAndPrevious)
                    }
                    .labelsHidden()
                    .frame(width: 112)

                    Spacer()

                    Button(store.t("导入...", "Import...")) {
                        store.importFrameImage(for: kf.id)
                    }
                    .studioSecondaryButton()
                    .controlSize(.small)

                    Button(store.t("生成", "Generate")) {
                        store.generateFrames(targetFrameID: kf.id)
                    }
                    .studioSecondaryButton()
                    .controlSize(.small)
                    .disabled(store.isBusy)

                    Button(role: .destructive) {
                        deleteKeyframe(at: idx)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .disabled(totalCount <= 2)
                }

                TextField(
                    "",
                    text: Binding(
                        get: { store.recipe?.keyframes[idx].light ?? "" },
                        set: { store.recipe?.keyframes[idx].light = $0 }
                    ),
                    prompt: Text(store.t("光线与氛围描述", "Lighting & atmosphere"))
                )
                .studioFormInputField(width: nil)

                TextField(
                    "",
                    text: Binding(
                        get: { store.recipe?.keyframes[idx].action ?? "" },
                        set: { store.recipe?.keyframes[idx].action = $0 }
                    ),
                    prompt: Text(store.t("画面动作 / 剧情描述", "Scene / action"))
                )
                .studioFormInputField(width: nil)
            }
        }
        .padding(14)
        .studioGlassSurface(cornerRadius: 16)
    }

    private func appendKeyframe() {
        guard var recipe = store.recipe else { return }
        let nextNum = recipe.keyframes.count + 1
        let id = String(format: "k%02d", nextNum)
        let lastMinutes = recipe.keyframes.last?.time.minutesSinceMidnight ?? 480
        let newTime = TimeOfDay(minutesSinceMidnight: (lastMinutes + 60) % 1440)
        recipe.keyframes.append(KeyframeSpec(
            id: id,
            time: newTime,
            light: store.t("自然过渡光影", "Natural transitional lighting"),
            action: store.t("新分镜画面描述", "New storyboard panel action"),
            reference: recipe.mode == .comic ? .anchorAndPrevious : .anchor
        ))
        if recipe.mode == .comic {
            recipe.schedule.targetFrameCount = recipe.keyframes.count
        }
        store.recipe = recipe
    }

    private func deleteKeyframe(at index: Int) {
        guard var recipe = store.recipe, recipe.keyframes.indices.contains(index), recipe.keyframes.count > 2 else { return }
        recipe.keyframes.remove(at: index)
        if recipe.mode == .comic {
            recipe.schedule.targetFrameCount = recipe.keyframes.count
        }
        store.recipe = recipe
    }
}
