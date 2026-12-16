import AppKit
import CryptoKit
import DynamicStoryCore
import ImageIO
import SwiftUI

struct GenerationReviewSheet: View {
    @Bindable var store: WorkspaceStore
    let frameIDs: [String]
    let isBatch: Bool
    let onConfirm: (String) -> Void
    @State private var revision = ""

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @Environment(\.locale) private var locale
    @AppStorage("dsw.image.costRates.v1") private var savedRates = Data()
    @State private var anchorPreview: NSImage?
    @State private var previewedAnchorURL: URL?
    @State private var previewedAnchorVersion: AnchorFileVersion?
    @State private var anchorChanged = false
    @State private var showSafeArea = true
    @State private var rateProfile: String?
    @State private var unitPrice = ""
    @State private var currency = ""
    @State private var rememberRate = false

    private enum Operation {
        case trial, draw, redraw, batch
    }

    private struct SavedRate: Codable, Equatable {
        let price: String
        let currency: String
    }

    private struct AnchorFileVersion: Equatable {
        let fileNumber: UInt64
        let size: UInt64
        let modifiedAt: Date

        init?(at url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
                  let fileNumber = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modifiedAt = attributes[.modificationDate] as? Date else { return nil }
            self.fileNumber = fileNumber.uint64Value
            self.size = size.uint64Value
            self.modifiedAt = modifiedAt
        }
    }

    private var estimate: ImageCostEstimate {
        ImageCostEstimate(frameCount: frameIDs.count, enteredPrice: unitPrice, currencyCode: currency, locale: locale)
    }

    var body: some View {
        Group {
            if let recipe = store.recipe, let workspace = store.workspace {
                review(recipe: recipe, workspace: workspace)
            } else {
                VStack(spacing: 14) {
                    Text(store.t("找不到待绘制的项目。", "The project to draw is unavailable."))
                    Button(store.t("关闭", "Close")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 720)
        .frame(minHeight: 530, idealHeight: 630, maxHeight: 650)
    }

    private func review(recipe: Recipe, workspace: ProjectWorkspace) -> some View {
        let model = store.effectiveImageModel
        let size = requestedSize(for: recipe.canvas)
        let profile = costProfile(model: model, size: size)
        let operation = operation(for: recipe, in: workspace)
        let resolvedAnchorURL = workspace.resolveAnchorImageURL(for: recipe)
        let anchorURL = store.generationReview?.targetURL ?? resolvedAnchorURL
        let anchorIsReady = anchorURL != nil && previewedAnchorURL == anchorURL && anchorPreview != nil
        let requestedFrames = Set(frameIDs)
        let moments = store.sortedKeyframes.filter { isBatch || requestedFrames.contains($0.id) }
        let requestIsAvailable = (isBatch ? !frameIDs.isEmpty : frameIDs.count == 1)
            && frameIDs.count == requestedFrames.count && requestedFrames.isSubset(of: Set(recipe.keyframes.map(\.id)))
        let providerIsReady = store.imageCredentialReady && !model.isEmpty

        return VStack(spacing: 0) {
            header(operation: operation, model: model, size: size, hasAnchorReference: resolvedAnchorURL != nil)

            Divider()

            ScrollViewReader { scroll in
                ScrollView {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 18) {
                            if anchorURL != nil {
                                anchorSection(url: anchorURL, isReady: anchorIsReady, recipe: recipe, workspace: workspace)
                                    .id("reviewAnchor")
                            }
                            if let count = recipe.references?.characterSheets.count, count > 0 {
                                Label(store.t("将发送 \(count) 张角色参考图", "\(count) character reference(s) will be sent"),
                                      systemImage: "person.crop.square")
                                    .font(.callout)
                            }
                            if let files = store.generationReview?.inputs.relativeFiles, !files.isEmpty {
                                DisclosureGroup(store.t("核对输入文件（\(files.count)）", "Review input files (\(files.count))")) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(files, id: \.self) { name in
                                            Text(verbatim: name).font(.system(.caption, design: .monospaced))
                                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.callout)
                            }
                            recipeGuides(recipe.styleBible)
                        }
                        .frame(width: 318, alignment: .leading)

                        VStack(alignment: .leading, spacing: 16) {
                            if operation == .redraw {
                                VStack(alignment: .leading, spacing: 6) {
                                    sectionTitle(store.t("本次修改要求（可选）", "Revision for this image (optional)"))
                                    TextField(store.t("例如，保留背景，修正猫的白爪", "Keep the setting and fix the cat’s white paws"),
                                              text: $revision, axis: .vertical)
                                        .lineLimit(2...4)
                                        .studioFormInputField(width: nil)
                                    costHint(store.t("只用于这次重画，不改写分镜。", "Applies once. Your storyboard stays unchanged."))
                                }
                            }
                            storyboard(moments, requested: requestedFrames, driver: recipe.schedule.effectiveDriver)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: previewedAnchorVersion) {
                    if anchorChanged { scroll.scrollTo("reviewAnchor", anchor: .top) }
                }
            }

            Divider()

            footer(
                operation: operation,
                providerIsReady: providerIsReady,
                canConfirm: requestIsAvailable && providerIsReady && !anchorChanged && (anchorURL == nil ? !isBatch : anchorIsReady)
                    && !store.isBusy && !store.isGeneratingFrames,
                anchorURL: anchorURL
            )
        }
        .onAppear { showSafeArea = store.showSafeAreaOverlay }
        .task(id: anchorURL) {
            refreshAnchorPreview(at: anchorURL)
        }
        .onChange(of: profile, initial: true) { _, newValue in loadRate(for: newValue) }
        .onChange(of: estimate) { saveRate(for: profile) }
        .onChange(of: rememberRate) { saveRate(for: profile) }
    }

    private func header(operation: Operation, model: String, size: String, hasAnchorReference: Bool) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title(for: operation))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(summary(for: operation, hasAnchorReference: hasAnchorReference))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 18) {
                fact(store.t("生图服务", "Image Service"), value: serviceName)
                    .frame(width: 207)
                fact(store.t("模型", "Model"), value: model.isEmpty ? store.t("未设置", "Unset") : model)
                fact(store.t("请求尺寸", "Requested Size"), value: size)
                    .frame(width: 128)
                fact(store.t("本次张数", "Images in Request"), value: frameCountLabel)
                    .frame(width: 95)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
    }

    private var serviceName: String {
        guard let url = try? ServiceEndpoint.validated(store.effectiveImageBaseURL), let host = url.host else {
            return store.t("请检查服务地址", "Check service URL")
        }
        return host + (url.port.map { ":\($0)" } ?? "")
    }

    private var requestSummary: String {
        let kinds = store.generationReview?.inputs.kinds ?? []
        var materials = [store.t("绘制说明", "drawing instructions")]
        for kind in kinds {
            switch kind {
            case .existingFrame: materials.append(store.t("本幕原图", "current image"))
            case .anchor: materials.append(store.t("母图", "anchor"))
            case .previousFrame: materials.append(store.t("上一幕", "previous frame"))
            case .characterReference: materials.append(store.t("角色参考图", "character references"))
            }
        }
        return store.t("确认后向 \(serviceName) 发送" + materials.joined(separator: "、") + "。",
                       "Confirm to send " + materials.joined(separator: ", ") + " to \(serviceName).")
    }

    private func fact(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .monospacedDigit()
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(value)
        .accessibilityElement(children: .combine)
    }

    private var costSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .bottom, spacing: 12) {
                rateField(store.t("每张单价", "Price per Image"), value: $unitPrice, example: store.t("可选", "Optional"))
                    .frame(width: 122)
                rateField(store.t("货币代码", "Currency Code"), value: $currency, example: "CNY / USD")
                    .frame(width: 104)
                Toggle(store.t("在此 Mac 上记住单价", "Remember Rate on This Mac"), isOn: $rememberRate)
                    .toggleStyle(.checkbox)
                    .padding(.bottom, 2)
                    .help(store.t(
                        "按服务地址、模型和请求尺寸记住你输入的单价与货币。",
                        "Remembers your entered rate and currency for this service address, model, and requested size."
                    ))
            }
            .textFieldStyle(.roundedBorder)

            if !unitPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, estimate.pricePerImage == nil {
                costHint(store.t("请输入非负的每张单价，不加货币符号或千位分隔符。", "Enter a nonnegative per-image price without currency symbols or grouping separators."))
            } else if !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, estimate.currencyCode == nil {
                costHint(store.t("请输入三位货币代码，例如 CNY 或 USD。", "Enter a three-letter currency code such as CNY or USD."))
            } else {
                costHint(store.t(
                    "可填写服务商的每张单价和货币代码，也可留空。",
                    "Enter your provider’s per-image rate and currency code, or leave these fields blank."
                ))
            }
        }
    }

    private func rateField(_ title: String, value: Binding<String>, example: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .accessibilityHidden(true)
            TextField(title, text: value, prompt: Text(example))
                .labelsHidden()
        }
    }

    private var estimatedAmount: String {
        guard let total = estimate.estimatedTotal, let code = estimate.currencyCode else {
            return store.t("未知", "Unknown")
        }
        let number = total.formatted(.number.locale(locale).precision(.fractionLength(0...38)))
        return "\(code) \(number)"
    }

    private func costHint(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func anchorSection(url: URL?, isReady: Bool, recipe: Recipe, workspace: ProjectWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle(store.generationReview?.targetURL != nil
                    ? store.t("待修改的原图", "Image to Edit")
                    : store.t("本次使用的母图", "Anchor Image"))
                Spacer(minLength: 8)
                Toggle(store.t("显示桌面安全区", "Show Desktop Safe Area"), isOn: $showSafeArea)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(!isReady)
            }

            if isReady, let anchorPreview, let url {
                Image(nsImage: anchorPreview)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if showSafeArea {
                            SafeAreaOverlayView(language: store.appLanguage)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: .infinity, maxHeight: 190)
                    .accessibilityLabel(store.t("本次绘制的主输入图", "Primary input image"))

                Text(anchorSource(for: url, recipe: recipe, workspace: workspace))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if anchorChanged {
                    costHint(store.t("图片已变化。请取消并重新打开确认页。", "The image changed. Cancel and reopen this review."))
                }
            } else if let url, previewedAnchorURL != url {
                ProgressView(store.t("正在读取图片…", "Loading Image…"))
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 72)
            } else {
                Label(
                    store.t("无法预览，请返回项目检查原图。", "Preview unavailable. Check the project image."),
                    systemImage: "photo.badge.exclamationmark"
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func storyboard(_ moments: [KeyframeSpec], requested: Set<String>, driver: ScheduleDriver) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle(store.t("时间与分镜", "Schedule & Storyboard"))
            if isBatch {
                let existingCount = moments.filter { !requested.contains($0.id) }.count
                if existingCount > 0 {
                    costHint(store.t("保留已完成的 \(existingCount) 张，本次费用不计入这些画面。", "This request keeps the \(existingCount) completed frames and excludes them from the estimate."))
                }
            }

            ForEach(moments) { moment in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(momentTitle(moment, driver: driver))
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                        Spacer(minLength: 6)
                        if isBatch {
                            let included = requested.contains(moment.id)
                            Text(included ? store.t("本次绘制", "In This Request") : store.t("已完成", "Complete"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let prompt = nonempty(moment.promptOverride) {
                        reviewText(store.t("自定义提示词", "Custom Prompt"), value: prompt)
                    } else {
                        reviewText(store.t("光线", "Lighting"), value: nonempty(moment.light))
                        reviewText(store.t("画面与动作", "Scene & Action"), value: nonempty(moment.action))
                    }
                }
                Divider()
            }
        }
    }

    private func recipeGuides(_ style: StyleBible) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(store.t("角色、场景与风格", "Characters, Setting & Style"))
            reviewText(store.t("角色", "Characters"), value: nonempty(style.characterGuide) ?? store.t("未单独填写", "No separate description"))
            reviewText(store.t("场景", "Setting"), value: nonempty(style.sceneGuide) ?? store.t("未单独填写", "No separate description"))
            reviewText(store.t("画风", "Art Style"), value: nonempty(style.artStyle))
            reviewText(store.t("固定元素", "Locked Elements"), value: nonempty(style.lockedElements.joined(separator: "\n")))
            reviewText(store.t("构图与留白", "Composition & Safe Area"), value: nonempty(style.safeAreaRule))
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func reviewText(_ label: String, value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private func footer(operation: Operation, providerIsReady: Bool, canConfirm: Bool, anchorURL: URL?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let size = store.generationReview?.canvas.size {
                costHint(store.t("尺寸不同时将等比缩放并居中裁切为 \(size)，原图留在历史记录。",
                                 "Different sizes will be scaled and center-cropped to \(size). Originals stay in History."))
            }
            if !providerIsReady {
                HStack(spacing: 12) {
                    Label(store.t("请先设置生图模型与密钥。", "Set up the image model and API key first."), systemImage: "gearshape")
                        .font(.callout)
                    Spacer(minLength: 8)
                    Button(store.t("打开生图设置", "Open Image Settings")) {
                        store.selectedSettingsTab = .image
                        openSettings()
                    }
                    .studioSecondaryButton()
                }
            }

            costSection

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(store.t("本次估算费用", "Estimated Cost"))
                    .font(.callout.weight(.medium))
                Text(estimatedAmount)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                Spacer(minLength: 4)
                Text(store.t("实际账单以服务商为准。", "Your provider determines the actual charge."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .center, spacing: 12) {
                Text(requestSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button(store.t("取消并返回", "Cancel & Return")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .studioSecondaryButton()
                    .fixedSize()
                Button(confirmLabel(for: operation)) {
                    if let anchorURL, AnchorFileVersion(at: anchorURL) != previewedAnchorVersion {
                        anchorChanged = true
                        refreshAnchorPreview(at: anchorURL)
                        return
                    }
                    onConfirm(operation == .redraw ? revision : "")
                }
                .studioPrimaryButton()
                .disabled(!canConfirm)
                .fixedSize()
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func operation(for recipe: Recipe, in workspace: ProjectWorkspace) -> Operation {
        if isBatch { return .batch }
        if let id = frameIDs.first, workspace.resolveFrameURL(for: id) != nil { return .redraw }
        return workspace.resolveAnchorFrameID(for: recipe) == nil ? .trial : .draw
    }

    private func title(for operation: Operation) -> String {
        switch operation {
        case .trial: store.t("试画第一张母图", "Draw a Trial Anchor")
        case .draw: store.t("绘制这一幕", "Draw This Moment")
        case .redraw: store.t("重画这一幕", "Redraw This Moment")
        case .batch: store.t("审阅母图，再绘制剩余画面", "Review the Anchor and Draw Remaining Images")
        }
    }

    private func summary(for operation: Operation, hasAnchorReference: Bool) -> String {
        switch operation {
        case .trial:
            if hasAnchorReference {
                return store.t("本次用已导入的母图参考试画一张，方便先检查画风、构图和桌面留白。", "This request uses the imported anchor reference to draw one trial image for checking style, composition, and safe area.")
            }
            return store.t("本次只试画一张。你可以先检查画风、构图和桌面留白。", "This request draws one trial image. You can check the style, composition, and desktop safe area before continuing.")
        case .draw: return store.t("本次绘制所选的空白画面。", "This request draws the selected empty frame.")
        case .redraw: return store.t("以这一幕的原图为第一张编辑输入。成功后替换这一幕，旧版保留在历史记录。", "Edit this frame using its current image as the primary input. The previous version stays in History.")
        case .batch: return store.t("确认母图和分镜后补齐缺少的画面。取消可返回项目修改。", "Confirm the anchor and storyboard to draw the missing frames. Cancel to return to the project and make changes.")
        }
    }

    private func confirmLabel(for operation: Operation) -> String {
        switch operation {
        case .trial: store.t("确认并试画", "Confirm & Draw Trial")
        case .draw: store.t("确认并绘制", "Confirm & Draw")
        case .redraw: store.t("确认并重画", "Confirm & Redraw")
        case .batch: store.t("确认并绘制 \(frameIDs.count) 张", "Confirm & Draw \(frameIDs.count)")
        }
    }

    private var frameCountLabel: String {
        if frameIDs.count == 1 { return store.t("1 张", "1 image") }
        return store.t("\(frameIDs.count) 张", "\(frameIDs.count) images")
    }

    private func requestedSize(for canvas: CanvasConfig) -> String {
        switch store.imagePreset {
        case .gemini:
            return "\((canvas.imageSize ?? .k2).rawValue) · \(canvas.aspectRatio)"
        case .openai, .other:
            let size = OpenAIImageProvider.requestedSize(for: canvas.aspectRatio, model: store.effectiveImageModel)
            return "\(size.replacingOccurrences(of: "x", with: " × ")) px"
        }
    }

    private func anchorSource(for url: URL, recipe: Recipe, workspace: ProjectWorkspace) -> String {
        if store.generationReview?.targetURL == url {
            return store.t("本幕原图 · 安全区标线不会发送", "Current image · Guides are never sent")
        }
        if let referencePath = recipe.references?.anchorImage, (try? workspace.resolveReferenceImageURL(referencePath)) == url {
            return store.t("已导入的母图参考", "Imported Anchor Reference")
        }
        if let frameID = workspace.resolveAnchorFrameID(for: recipe),
           let frame = recipe.keyframes.first(where: { $0.id == frameID }) {
            let moment = momentTitle(frame, driver: recipe.schedule.effectiveDriver)
            return store.t("来自项目中的 \(moment) 画面", "From the Project’s \(moment) Frame")
        }
        return url.lastPathComponent
    }

    private func momentTitle(_ moment: KeyframeSpec, driver: ScheduleDriver) -> String {
        let time = moment.time.formatted
        return driver == .solar ? "\(time) · \(store.solarPhaseLabel(moment.effectiveSolarPhase))" : time
    }

    private func nonempty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func costProfile(model: String, size: String) -> String {
        let address = store.effectiveImageBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let values = [store.imagePreset.rawValue, address, model, size]
        // Keep the endpoint out of the persisted preference key.
        let digest = SHA256.hash(data: Data(values.joined(separator: "\n").utf8))
        return Data(digest).base64EncodedString()
    }

    private func loadRate(for profile: String) {
        let rate = (try? JSONDecoder().decode([String: SavedRate].self, from: savedRates))?[profile]
        rateProfile = profile
        unitPrice = rate?.price ?? ""
        currency = rate?.currency ?? ""
        rememberRate = rate != nil
    }

    private func saveRate(for profile: String) {
        guard rateProfile == profile else { return }
        var rates = (try? JSONDecoder().decode([String: SavedRate].self, from: savedRates)) ?? [:]
        let previous = rates[profile]
        if rememberRate, let price = estimate.pricePerImage, let code = estimate.currencyCode {
            rates[profile] = SavedRate(price: price.description, currency: code)
        } else {
            rates.removeValue(forKey: profile)
        }
        if previous != rates[profile], let updated = try? JSONEncoder().encode(rates) {
            savedRates = updated
        }
    }

    private func refreshAnchorPreview(at url: URL?) {
        previewedAnchorURL = url
        guard let url, let version = AnchorFileVersion(at: url), let preview = Self.loadAnchorPreview(url),
              AnchorFileVersion(at: url) == version else {
            anchorPreview = nil
            previewedAnchorVersion = nil
            return
        }
        anchorPreview = preview
        previewedAnchorVersion = version
    }

    private static func loadAnchorPreview(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1080,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }
}
