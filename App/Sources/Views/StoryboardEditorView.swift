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
                // Left column: Style Bible & Optional LLM Storyteller
                Form {
                    Section("Optional Storyteller LLM") {
                        TextField("Describe your 24-hour theme or story...", text: $ideaPrompt, axis: .vertical)
                            .lineLimit(3...5)
                        Stepper("Keyframes to Draft: \(draftFrameCount)", value: $draftFrameCount, in: 2...24)
                        Button("Generate Storyboard Draft") {
                            store.runStoryboardGeneration(idea: ideaPrompt, frameCount: draftFrameCount)
                        }
                        .disabled(ideaPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)
                    }

                    Section("Style Bible") {
                        TextField("Art Style", text: Binding(
                            get: { store.recipe?.styleBible.artStyle ?? "" },
                            set: { store.recipe?.styleBible.artStyle = $0 }
                        ), axis: .vertical)
                        .lineLimit(2...4)

                        TextField("Safe Area Rule", text: Binding(
                            get: { store.recipe?.styleBible.safeAreaRule ?? "" },
                            set: { store.recipe?.styleBible.safeAreaRule = $0 }
                        ), axis: .vertical)
                        .lineLimit(2...4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Locked Elements")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(recipe.styleBible.lockedElements.enumerated()), id: \.offset) { idx, elem in
                                HStack {
                                    Text(elem)
                                        .font(.callout)
                                    Spacer()
                                    Button(role: .destructive) {
                                        store.recipe?.styleBible.lockedElements.remove(at: idx)
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            HStack {
                                TextField("Add locked visual element...", text: $newLockedElement)
                                Button("Add") {
                                    let trimmed = newLockedElement.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty else { return }
                                    store.recipe?.styleBible.lockedElements.append(trimmed)
                                    newLockedElement = ""
                                }
                            }
                        }
                    }

                    Section("Batch Generation Actions") {
                        Button("Step 1: Generate Anchor Frame Only") {
                            store.generateFrames(anchorOnly: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)

                        Button("Step 2: Generate All Keyframes") {
                            store.generateFrames(anchorOnly: false)
                        }
                        .disabled(store.isBusy)
                    }
                }
                .formStyle(.grouped)
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 420)

                // Right column: Keyframe Storyboard Table
                VStack(spacing: 0) {
                    HStack {
                        Text("Keyframes (\(recipe.keyframes.count))")
                            .font(.headline)
                        Spacer()
                        Button {
                            appendKeyframe()
                        } label: {
                            Label("Add Keyframe", systemImage: "plus")
                        }
                    }
                    .padding(12)

                    Divider()

                    List {
                        ForEach(Array(recipe.keyframes.enumerated()), id: \.element.id) { idx, kf in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Text(kf.id)
                                        .font(.system(.headline, design: .monospaced))
                                        .frame(width: 90, alignment: .leading)

                                    Text(kf.time.formatted)
                                        .font(.system(.body, design: .monospaced))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(.quaternary, in: Capsule())

                                    Picker("Ref", selection: Binding(
                                        get: { store.recipe?.keyframes[idx].reference ?? .anchor },
                                        set: { store.recipe?.keyframes[idx].reference = $0 }
                                    )) {
                                        Text("anchor").tag(ReferenceStrategy.anchor)
                                        Text("anchor+prev").tag(ReferenceStrategy.anchorAndPrevious)
                                    }
                                    .labelsHidden()
                                    .frame(width: 120)

                                    Spacer()

                                    if store.frameImages[kf.id] != nil {
                                        Image(systemName: "photo.fill")
                                            .foregroundStyle(.green)
                                    } else {
                                        Image(systemName: "photo")
                                            .foregroundStyle(.secondary)
                                    }

                                    Button("Import...") {
                                        store.importFrameImage(for: kf.id)
                                    }
                                    .controlSize(.small)

                                    Button("Generate") {
                                        store.generateFrames(targetFrameID: kf.id)
                                    }
                                    .controlSize(.small)
                                    .disabled(store.isBusy)

                                    Button(role: .destructive) {
                                        deleteKeyframe(at: idx)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(recipe.keyframes.count <= 2)
                                }

                                TextField("Lighting", text: Binding(
                                    get: { store.recipe?.keyframes[idx].light ?? "" },
                                    set: { store.recipe?.keyframes[idx].light = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)

                                TextField("Scene / Action", text: Binding(
                                    get: { store.recipe?.keyframes[idx].action ?? "" },
                                    set: { store.recipe?.keyframes[idx].action = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
        }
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
            light: "自然过渡光影",
            action: "新分镜画面描述",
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
