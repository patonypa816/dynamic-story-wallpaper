import DynamicStoryCore
import SwiftUI

struct CreationSheet: View {
    @Bindable var store: WorkspaceStore
    @Bindable var session: CreationSession
    @Environment(\.openSettings) private var openSettings

    private func t(_ zh: String, _ en: String) -> String { store.t(zh, en) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label(t("AI 创作", "Create with AI"), systemImage: "sparkles")
                    .font(.title2.weight(.semibold))
                Spacer()
                let steps = [t("创意", "Idea"), t("方向", "Direction"), t("分镜", "Storyboard")]
                ForEach(steps.indices, id: \.self) { index in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Text(steps[index])
                        .fontWeight(index == session.step.rawValue ? .semibold : .regular)
                        .foregroundStyle(index == session.step.rawValue ? Color.accentColor : .secondary)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch session.step {
                    case .idea: idea
                    case .direction: direction
                    case .storyboard: storyboard
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .disabled(session.task != nil)
            }
            .id(session.step)
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let message = session.error ?? (session.step == .storyboard ? validationMessage : nil) {
                    Text(message).foregroundStyle(.red).lineLimit(3).help(message).textSelection(.enabled)
                }
                if session.step != .storyboard && session.task == nil {
                    providerNote
                }
                controls
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 790, height: 562)
        .onDisappear { session.stop() }
    }

    private var validationMessage: String? {
        guard let issue = session.validationIssue else { return nil }
        switch issue.code {
        case "EMPTY_TITLE": return t("请填写作品标题。", "Add a project title.")
        case "EMPTY_ART_STYLE": return t("请在统一设定里填写画风。", "Add an art style in the shared settings.")
        case "DUPLICATE_KEYFRAME_TIME": return t("两幕的时间相同，请为每幕选择不同的时间。", "Choose a distinct time for every scene.")
        case "EMPTY_KEYFRAME_DESCRIPTION": return t("请为每幕至少填写光线或动作。", "Add a light or action description to each scene.")
        default: return issue.message
        }
    }

    private var idea: some View {
        Group {
            Text(t("想让桌面上的一天怎样展开？", "What should happen over the course of a day?"))
                .font(.title.weight(.medium))
            TextField(t("例如，橘猫在海边书店值班，从清晨开门到深夜打烊。", "An orange cat runs a seaside bookshop from dawn to closing time."),
                      text: $session.idea, axis: .vertical)
                .lineLimit(3...6)
                .font(.title3)
                .studioFormInputField(width: nil)
            HStack {
                Text(t("试试", "Try")).foregroundStyle(.secondary)
                Button(t("书店里的橘猫", "Bookshop cat")) {
                    session.idea = t("一只戴蓝领巾的橘猫照看海边书店，从早晨整理新书到深夜在收银台打盹。",
                                     "An orange cat in a blue scarf runs a seaside bookshop, from sorting new books to dozing at the counter at night.")
                    session.mode = .comic
                }
                Button(t("山窗晨昏", "Mountain light")) {
                    session.idea = t("从木屋的同一扇窗望向雪山，晨雾散去，夕照染红雪峰，夜里银河升起。",
                                     "A fixed cabin window frames snowy peaks as fog lifts, sunset catches the snow and the Milky Way rises.")
                    session.mode = .lighting
                }
            }
            .controlSize(.small)
            Divider()
            HStack(spacing: 24) {
                Picker(t("画面变化", "Mode"), selection: $session.mode) {
                    Text(t("连环画", "Story panels")).tag(WallpaperMode.comic)
                    Text(t("光影渐变", "Lighting")).tag(WallpaperMode.lighting)
                }
                .pickerStyle(.segmented)
                .onChange(of: session.mode) { _, mode in
                    session.count = mode == .comic ? 8 : 4
                    session.driver = mode == .comic ? .time : .solar
                }
                Stepper(t("\(session.count) 幕", "\(session.count) scenes"), value: $session.count, in: 2...24)
                    .monospacedDigit().fixedSize()
                Picker(t("切换", "Schedule"), selection: $session.driver) {
                    ForEach(ScheduleDriver.allCases, id: \.self) { value in
                        Text(store.driverLabel(value)).tag(value)
                    }
                }
                .fixedSize()
            }
            Text(session.mode == .comic
                 ? t("每幕独立切换，适合角色有动作的故事。每幕需要一张图。", "One image per scene. Hard cuts keep character actions distinct.")
                 : t("固定机位，只改变光线和天气。建议 4–8 幕，导出时由本机补到 24 帧。", "Keep the camera fixed. Start with 4–8 lighting changes and interpolate to 24 frames locally."))
                .foregroundStyle(.secondary)
            Label(t("下一步先看文字方案。确认分镜后，可选一幕试画，再决定是否画完整套。",
                    "Review the text first. After saving the storyboard, try one image before drawing the set."),
                  systemImage: "rectangle.stack")
                .foregroundStyle(.secondary)
        }
    }

    private var direction: some View {
        Group {
            Text(t("选一个方向，再把细节调成你想要的样子", "Choose a direction and refine the details"))
                .font(.title2.weight(.semibold))
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.directions.indices, id: \.self) { index in
                        let item = session.directions[index]
                        let selected = session.selection == index
                        Button { session.selection = index } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).font(.headline).lineLimit(2)
                                    Text(item.summary).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(12).contentShape(Rectangle())
                            .background(.tint.opacity(selected ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .frame(width: 275)
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    let item = $session.directions[session.selection]
                    field(t("剧情", "Story"), item.summary)
                    field(t("画风", "Art style"), item.artStyle)
                    field(t("角色设定", "Character"), item.characterGuide)
                    field(t("场景与机位", "Scene and camera"), item.sceneGuide)
                }
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            TextField(title, text: text, axis: .vertical).lineLimit(1...5).studioFormInputField(width: nil)
        }
    }

    private func optionalText(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private var storyboard: some View {
        Group {
            HStack {
                TextField(t("作品标题", "Project title"), text: $session.draft.title)
                    .font(.title2.weight(.semibold)).studioFormInputField(width: nil)
                Text("\(store.modeLabel(session.mode)) · \(store.driverLabel(session.driver))")
                    .foregroundStyle(.secondary)
            }
            DisclosureGroup(t("统一画风、角色与场景", "Shared art style, character and scene")) {
                VStack(alignment: .leading, spacing: 10) {
                    field(t("画风", "Art style"), $session.draft.styleBible.artStyle)
                    field(t("角色设定", "Character"), optionalText($session.draft.styleBible.characterGuide))
                    field(t("场景设定", "Scene"), optionalText($session.draft.styleBible.sceneGuide))
                    field(t("留白", "Safe area"), $session.draft.styleBible.safeAreaRule)
                    ForEach(session.draft.styleBible.lockedElements.indices, id: \.self) { index in
                        field(t("固定元素", "Keep fixed"), $session.draft.styleBible.lockedElements[index])
                    }
                }
                .padding(.leading, 16).padding(.top, 8)
            }
            Text(t("选一幕试画，建议选角色和场景都清晰的一幕。保存时会按时间排序。",
                   "Pick a trial scene with a clear view of the subject and setting. Scenes are sorted by time on save."))
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text(t("试画", "Trial"))
                    Text(t("时间", "Time"))
                    Text(t("光线", "Light"))
                    Text(t("动作与画面", "Action and composition"))
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                ForEach($session.draft.keyframes) { $frame in
                    GridRow {
                        Button { session.trialID = frame.id } label: {
                            Image(systemName: session.trialID == frame.id ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(session.trialID == frame.id ? Color.accentColor : .secondary)
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("试画 \(frame.time.formatted)", "Try \(frame.time.formatted)"))
                        TimeOfDayPicker(title: "", time: $frame.time).fixedSize()
                        TextField(t("光线", "Light"), text: $frame.light, axis: .vertical)
                            .lineLimit(1...4).studioFormInputField(width: nil).frame(width: 230)
                        TextField(t("动作", "Action"), text: $frame.action, axis: .vertical)
                            .lineLimit(1...4).studioFormInputField(width: nil)
                    }
                }
            }
        }
    }

    private var providerNote: some View {
        HStack {
            if store.storytellerCredentialReady {
                let host = (try? ServiceEndpoint.validated(store.effectiveStorytellerURL))?.host ?? "—"
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(host) · \(store.effectiveStorytellerModel)").lineLimit(2).textSelection(.enabled)
                    Text(t("生成时仅发送创意和分镜相关文字，可能计费。", "Each generation sends creative text only and may incur a fee."))
                        .font(.caption)
                }
            } else {
                Text(t("先在设置中添加编剧模型与密钥。", "Set up a storyteller model and API key to begin."))
            }
            Spacer()
            Button(t("编剧设置…", "Storyteller Settings…")) {
                store.selectedSettingsTab = .storyteller
                openSettings()
            }
            .buttonStyle(.link)
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private var directionComplete: Bool {
        let item = session.directions[session.selection]
        return [item.summary, item.artStyle, item.characterGuide, item.sceneGuide].allSatisfy {
            $0.rangeOfCharacter(from: .alphanumerics) != nil
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(t("取消", "Cancel")) {
                session.stop()
                store.creationSession = nil
            }
            .keyboardShortcut(.cancelAction)
            if session.task != nil {
                Spacer()
                ProgressView().controlSize(.small)
                Text(t("编剧正在构思…", "Drafting…"))
                Button(t("停止", "Stop")) { session.stop() }
            } else {
                if session.step != .idea {
                    Button(t("上一步", "Back")) {
                        session.error = nil
                        session.step = session.step == .storyboard && !session.directions.isEmpty ? .direction : .idea
                    }
                }
                Spacer(minLength: 4)
                if let saved = session.resumableStep {
                    Button(saved == .storyboard ? t("回到已有分镜", "Resume draft") : t("回到已有方向", "Resume directions")) {
                        session.error = nil
                        session.step = saved
                    }
                    .help(t("保留刚才的编辑，不再次调用模型。", "Keep your edits without a new model request."))
                }
                switch session.step {
                case .idea:
                    let unavailable = !store.storytellerCredentialReady || session.idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button(t("直接写分镜", "Skip to storyboard")) { session.request(.storyboard, using: store) }
                        .studioSecondaryButton().disabled(unavailable)
                    Button(t("构思三个方向", "Suggest three directions")) { session.request(.direction, using: store) }
                        .studioPrimaryButton().disabled(unavailable)
                case .direction:
                    Button(t("撰写 \(session.count) 幕分镜", "Draft \(session.count) scenes")) {
                        session.request(.storyboard, using: store)
                    }
                    .studioPrimaryButton()
                    .disabled(!store.storytellerCredentialReady || !directionComplete)
                case .storyboard:
                    if session.canApplyInPlace {
                        Toggle(t("应用到当前项目", "Replace storyboard"), isOn: $session.applyInPlace)
                    } else {
                        Text(t("另存为新项目", "Save as new project")).foregroundStyle(.secondary)
                    }
                    Button(t("只保存分镜", "Save only")) { session.save(using: store, trial: false) }
                        .studioSecondaryButton().disabled(session.validationIssue != nil)
                    Button(t("确认分镜并试画…", "Save & review trial…")) { session.save(using: store, trial: true) }
                        .studioPrimaryButton().disabled(session.validationIssue != nil)
                }
            }
        }
        .controlSize(.large)
    }
}
