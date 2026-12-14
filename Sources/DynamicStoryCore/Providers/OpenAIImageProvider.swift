import Foundation

/// OpenAI Images / Edits compatible image provider.
/// Works out of the box with OpenAI (`gpt-image-1`) and any third-party OpenAI-compatible image gateway ("Other / Custom").
public struct OpenAIImageProvider: ImageEditProvider {
    public static let defaultBaseURL = "https://api.openai.com/v1"
    public static let defaultModel = "gpt-image-1"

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
            throw ProviderError.invalidEndpoint(urlString)
        }

        let payload: [String: Any] = [
            "model": model,
            "prompt": request.prompt,
            "size": Self.requestedSize(for: request.aspectRatio),
            "n": 1,
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let resp = try await sendChecked(req)
        return try await parseImageResponse(resp.body)
    }

    public func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        let urlString = "\(baseURL)/images/edits"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint(urlString)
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
        appendField("size", Self.requestedSize(for: request.aspectRatio))

        var refs: [ReferenceImageInput] = [request.anchorImage]
        if let prev = request.previousImage {
            refs.append(prev)
        }
        refs.append(contentsOf: request.characterReferences)

        let fieldName = refs.count > 1 ? "image[]" : "image"
        for (idx, ref) in refs.enumerated() {
            let ext = ref.mimeType.contains("jpeg") ? "jpg" : "png"
            appendFile(fieldName, filename: "ref_\(idx).\(ext)", mimeType: ref.mimeType, data: ref.data)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = body

        let resp = try await sendChecked(req)
        return try await parseImageResponse(resp.body)
    }

    // MARK: - Helpers

    public static func requestedSize(for aspectRatio: String) -> String {
        switch aspectRatio {
        case "1:1": return "1024x1024"
        case "9:16", "3:4": return "1024x1536"
        default: return "1536x1024" // Best landscape match for OpenAI gpt-image-1
        }
    }

    private func sendChecked(_ request: URLRequest) async throws -> HTTPResponseData {
        let resp = try await transport.send(request)
        guard (200..<300).contains(resp.statusCode) else {
            let rawText = String(data: resp.body, encoding: .utf8) ?? "<binary error>"
            let safeText = SecretRedactor.redact(String(rawText.prefix(500)), secrets: [apiKey])
            throw ProviderError.httpError(
                statusCode: resp.statusCode,
                message: safeText,
                hint: "Check your image provider baseURL, model ('\(model)'), and API key in Settings."
            )
        }
        return resp
    }

    private func parseImageResponse(_ data: Data) async throws -> GeneratedImage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]],
              let first = items.first else {
            throw ProviderError.invalidResponse("Missing data[0] in OpenAI-compatible image response.")
        }

        if let b64 = first["b64_json"] as? String,
           let imgData = Data(base64Encoded: b64) {
            return GeneratedImage(data: imgData, mimeType: "image/png", textNote: first["revised_prompt"] as? String)
        }

        if let urlStr = first["url"] as? String, let imgURL = URL(string: urlStr) {
            let downloadResp = try await transport.send(URLRequest(url: imgURL))
            guard (200..<300).contains(downloadResp.statusCode), !downloadResp.body.isEmpty else {
                throw ProviderError.noImageReturned("Failed to download generated image from returned URL.")
            }
            let mime = downloadResp.headers["Content-Type"] ?? "image/png"
            return GeneratedImage(data: downloadResp.body, mimeType: mime, textNote: first["revised_prompt"] as? String)
        }

        throw ProviderError.noImageReturned(nil)
    }
}
