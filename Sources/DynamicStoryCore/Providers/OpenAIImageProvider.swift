import Foundation

/// OpenAI Images / Edits compatible image provider.
/// Supports OpenAI and third-party OpenAI-compatible image gateways ("Other / Custom").
public struct OpenAIImageProvider: ImageEditProvider {
    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-image-2"

    public let identifier: String
    public let apiKey: String
    public let model: String
    public let baseURL: String
    public let transport: any HTTPTransport

    public init(
        identifier: String = "openai",
        apiKey: String,
        model: String = OpenAIImageProvider.defaultModel,
        baseURL: String = OpenAIImageProvider.defaultBaseURL,
        transport: any HTTPTransport = URLSessionHTTPTransport(timeoutInterval: 300)
    ) {
        self.identifier = identifier
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.transport = transport
    }

    public func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage {
        if let firstRef = request.referenceImages.first {
            return try await editFrame(FrameEditRequest(
                prompt: request.prompt,
                aspectRatio: request.aspectRatio,
                imageSize: request.imageSize,
                anchorImage: firstRef,
                previousImage: nil,
                characterReferences: Array(request.referenceImages.dropFirst())
            ))
        }

        let urlString = "\(baseURL)/images/generations"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint("OpenAI image generation")
        }

        let payload: [String: Any] = [
            "model": model,
            "prompt": request.prompt,
            "size": Self.requestedSize(for: request.aspectRatio, model: model),
            "n": 1,
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let resp = try await transport.sendProviderRequest(req)
        return try await parseImageResponse(resp.body)
    }

    public func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        let urlString = "\(baseURL)/images/edits"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint("OpenAI image edits")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()

        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        func appendFile(_ fieldName: String, filename: String, mimeType: String, data: Data) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n".data(using: .utf8)!)
        }

        appendField("model", model)
        appendField("prompt", request.prompt)
        appendField("size", Self.requestedSize(for: request.aspectRatio, model: model))

        let refs = request.referenceImages

        let fieldName = refs.count > 1 ? "image[]" : "image"
        for (idx, ref) in refs.enumerated() {
            let ext = GeneratedImage(data: ref.data, mimeType: ref.mimeType).preferredFileExtension
            appendFile(fieldName, filename: "ref_\(idx).\(ext)", mimeType: ref.mimeType, data: ref.data)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = body

        let resp = try await transport.sendProviderRequest(req)
        return try await parseImageResponse(resp.body)
    }

    // MARK: - Helpers

    public static func requestedSize(for aspectRatio: String, model: String = defaultModel) -> String {
        let variableSizeModels = [
            "gpt-image-2", "gpt-image-2-2026-04-21",
            "gpt-image-2.5-sunburst", "gpt-image-2.5-sunburst-2026-09-08",
            "gpt-image-2.5-flare", "gpt-image-2.5-flare-2026-09-08",
        ]
        if variableSizeModels.contains(model) {
            switch aspectRatio {
            case "16:9": return "1536x864"
            case "16:10": return "1536x960"
            case "9:16": return "864x1536"
            case "4:3": return "1536x1152"
            case "3:4": return "1152x1536"
            default: break
            }
        }
        switch aspectRatio {
        case "1:1": return "1024x1024"
        case "9:16", "3:4": return "1024x1536"
        default: return "1536x1024"
        }
    }

    private func parseImageResponse(_ data: Data) async throws -> GeneratedImage {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = root["data"] as? [[String: Any]],
              let first = items.first else {
            throw ProviderError.invalidResponse("Missing data[0] in OpenAI-compatible image response.")
        }

        if let b64 = first["b64_json"] as? String,
           let imgData = Data(base64Encoded: b64) {
            return GeneratedImage(data: imgData, mimeType: "image/png", textNote: sanitizedNote(first))
        }

        if let urlStr = first["url"] as? String {
            guard let imgURL = URL(string: urlStr), imgURL.scheme?.lowercased() == "https",
                  imgURL.host != nil, imgURL.user == nil, imgURL.password == nil else {
                throw ProviderError.noImageReturned("The generated image download URL is invalid.")
            }
            let downloadResp: HTTPResponseData
            do {
                // Compatible gateways may return a signed CDN URL. This GET has no API key or local inputs.
                downloadResp = try await transport.send(URLRequest(url: imgURL))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ProviderError.noImageReturned("Failed to download the generated image.")
            }
            guard (200..<300).contains(downloadResp.statusCode), !downloadResp.body.isEmpty else {
                throw ProviderError.noImageReturned("Failed to download generated image from returned URL.")
            }
            let mime = downloadResp.headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
            return GeneratedImage(data: downloadResp.body, mimeType: mime ?? "image/png", textNote: sanitizedNote(first))
        }

        throw ProviderError.noImageReturned(nil)
    }

    private func sanitizedNote(_ image: [String: Any]) -> String? {
        (image["revised_prompt"] as? String).map { SecretRedactor.redact($0, secrets: [apiKey]) }
    }
}
