import CryptoKit
import DynamicStoryCore
import Foundation

/// Offline preview. The digest binds the reviewed options to the recipe and attachments without
/// persisting prompts, key material or the private path of a service.
struct DrawingPlan: Encodable, Sendable {
    let dryRun = true
    let planID: String
    let origin: String
    let model: String
    let apiStyle: GeminiAPIStyle
    let requestedSize: ImageSizePreset
    let aspectRatio: String
    let canvasSize: String?
    let fitCanvas: Bool
    let plannedCount: Int
    let frameIDs: [String]
    let imageKinds: [GenerationInputKind]
    let inputFiles: [String]
    let hasInstruction: Bool
    let ignoresLegacyProviders: Bool

    init(recipe: Recipe, endpoint: String, model: String, apiStyle: GeminiAPIStyle,
         size: ImageSizePreset, canvas: FrameCanvas, inputs: GenerationInputReview,
         frameIDs: [String], target: String?, anchorOnly: Bool, regenerate: Bool, fit: Bool,
         instruction: String?) throws {
        let url = try ServiceEndpoint.validated(endpoint)
        origin = "\(url.scheme ?? "")://\(url.host ?? "")" + (url.port.map { ":\($0)" } ?? "")
        self.model = model
        self.apiStyle = apiStyle
        requestedSize = size
        aspectRatio = recipe.canvas.aspectRatio
        canvasSize = canvas.size?.description
        fitCanvas = fit
        self.frameIDs = frameIDs
        plannedCount = frameIDs.count
        imageKinds = inputs.kinds
        inputFiles = inputs.relativeFiles
        hasInstruction = instruction != nil
        ignoresLegacyProviders = recipe.providers != nil

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let settings = [DynamicStoryCore.version, endpoint, model, apiStyle.rawValue, size.rawValue,
                        canvasSize ?? "", canvas.anchorID ?? "", target ?? "", String(anchorOnly),
                        String(regenerate), String(fit), instruction ?? "", inputs.fileDigest]
        let parts = [try encoder.encode(recipe), try encoder.encode(settings), try encoder.encode(frameIDs),
                     try encoder.encode(imageKinds), try encoder.encode(inputFiles)]
        planID = SHA256.hash(data: try encoder.encode(parts)).map { String(format: "%02x", $0) }.joined()
    }

    var summary: String {
        var lines = [
            "Offline preview. No request sent.",
            "\(origin) · \(model) · \(apiStyle.rawValue) · \(requestedSize.rawValue) · \(aspectRatio)",
            "Frames (\(plannedCount)): \(frameIDs.joined(separator: ", "))",
            "Image inputs: \(imageKinds.map(\.rawValue).joined(separator: ", "))",
            "Local files: \(inputFiles.joined(separator: ", "))",
            "Canvas: \(canvasSize ?? "first image") · \(fitCanvas ? "center crop" : "strict size")",
            "Plan ID: \(planID)"
        ]
        if hasInstruction { lines.append("Includes a one-time revision instruction.") }
        if ignoresLegacyProviders { lines.append("Ignoring legacy recipe service settings.") }
        return lines.joined(separator: "\n")
    }
}
