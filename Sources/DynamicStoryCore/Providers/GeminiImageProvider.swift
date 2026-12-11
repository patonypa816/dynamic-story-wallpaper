import Foundation

/// Native URLSession Gemini Image API client supporting both the official Interactions API
/// (`POST /v1beta/interactions`) and classic `generateContent` (`POST /v1beta/models/{model}:generateContent`).
public struct GeminiImageProvider: ImageEditProvider {
    public static let defaultBaseURL = "https://generativelanguage.googleapis.com"
    public static let defaultModel = "gemini-nano-banana-2.1"

    public let identifier = "gemini"
    public let apiKey: String
    public let model: String
    public let apiStyle: GeminiAPIStyle
    public let baseURL: String
    public let transport: any HTTPTransport

    public init(
        apiKey: String,
        model: String = GeminiImageProvider.defaultModel,
        apiStyle: GeminiAPIStyle = .interactions,
        baseURL: String = GeminiImageProvider.defaultBaseURL,
        transport: any HTTPTransport = URLSessionHTTPTransport(timeoutInterval: 300)
    ) {
        self.apiKey = apiKey
        self.model = model
        self.apiStyle = apiStyle
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.transport = transport
    }

    public func generateAnchor(_ request: AnchorGenerationRequest) async throws -> GeneratedImage {
        try await execute(
            prompt: request.prompt,
            aspectRatio: request.aspectRatio,
            imageSize: request.imageSize,
            references: request.referenceImages
        )
    }

    public func editFrame(_ request: FrameEditRequest) async throws -> GeneratedImage {
        var refs: [ReferenceImageInput] = [request.anchorImage]
        if let prev = request.previousImage {
            refs.append(prev)
        }
        refs.append(contentsOf: request.characterReferences)
        return try await execute(
            prompt: request.prompt,
            aspectRatio: request.aspectRatio,
            imageSize: request.imageSize,
            references: refs
        )
    }

    // MARK: - Transport Dispatch

    private func execute(
        prompt: String,
        aspectRatio: String,
        imageSize: ImageSizePreset,
        references: [ReferenceImageInput]
    ) async throws -> GeneratedImage {
        switch apiStyle {
        case .interactions:
            return try await executeInteractions(
                prompt: prompt,
                aspectRatio: aspectRatio,
                imageSize: imageSize,
                references: references
            )
        case .generateContent:
            return try await executeGenerateContent(
                prompt: prompt,
                aspectRatio: aspectRatio,
                imageSize: imageSize,
                references: references
            )
        }
    }

    private func executeInteractions(
        prompt: String,
        aspectRatio: String,
        imageSize: ImageSizePreset,
        references: [ReferenceImageInput]
    ) async throws -> GeneratedImage {
        let urlString = "\(baseURL)/v1beta/interactions"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint(urlString)
        }

        var inputBlocks: [[String: Any]] = references.map { ref in
            [
                "type": "image",
                "mime_type": ref.mimeType,
                "data": ref.data.base64EncodedString(),
            ]
        }
        inputBlocks.append([
            "type": "text",
            "text": prompt,
        ])

        let payload: [String: Any] = [
            "model": model,
            "input": inputBlocks,
            "response_modalities": ["image"],
            "response_format": [
                "type": "image",
                "mime_type": "image/png",
                "aspect_ratio": aspectRatio,
                "image_size": imageSize.rawValue,
            ],
        ]

        let response = try await postJSON(url: url, payload: payload)
        return try parseInteractionsImage(from: response.body)
    }

    private func executeGenerateContent(
        prompt: String,
        aspectRatio: String,
        imageSize: ImageSizePreset,
        references: [ReferenceImageInput]
    ) async throws -> GeneratedImage {
        let urlString = "\(baseURL)/v1beta/models/\(model):generateContent"
        guard let url = URL(string: urlString) else {
            throw ProviderError.invalidEndpoint(urlString)
        }

        var parts: [[String: Any]] = references.map { ref in
            [
                "inline_data": [
                    "mime_type": ref.mimeType,
                    "data": ref.data.base64EncodedString(),
                ]
            ]
        }
        parts.append(["text": prompt])

        let payload: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": parts,
                ]
            ],
            "generationConfig": [
                "responseModalities": ["IMAGE"],
                "imageConfig": [
                    "aspectRatio": aspectRatio,
                    "imageSize": imageSize.rawValue,
                ],
            ],
        ]

        let response = try await postJSON(url: url, payload: payload)
        return try parseGenerateContentImage(from: response.body)
    }

    private func postJSON(url: URL, payload: [String: Any]) async throws -> HTTPResponseData {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let resp = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            let rawText = String(data: resp.body, encoding: .utf8) ?? "<binary error body>"
            let safeText = SecretRedactor.redact(String(rawText.prefix(600)), secrets: [apiKey])
            let hint: String?
            switch resp.statusCode {
            case 401, 403:
                hint = "Check your Gemini API key via `dsw auth status` or update it via `dsw auth set gemini`."
            case 429:
                hint = "Rate limit or quota exceeded. Wait briefly or switch to a lower-tier model."
            case 400:
                hint = "Verify model name ('\(model)'), apiStyle ('\(apiStyle.rawValue)'), and imageSize support."
            default:
                hint = nil
            }
            throw ProviderError.httpError(statusCode: resp.statusCode, message: safeText, hint: hint)
        }
        return resp
    }

    // MARK: - Response Parsing

    private func parseInteractionsImage(from data: Data) throws -> GeneratedImage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.invalidResponse("Root JSON is not an object.")
        }

        var textNotes: [String] = []
        var lastImage: (data: Data, mime: String)?

        // Standard v1/v1beta steps schema: steps[].type == "model_output" -> content[].type == "image"
        if let steps = root["steps"] as? [[String: Any]] {
            for step in steps {
                guard let content = step["content"] as? [[String: Any]] else { continue }
                for item in content {
                    let type = (item["type"] as? String)?.lowercased()
                    if type == "image",
                       let b64 = item["data"] as? String,
                       let imgData = Data(base64Encoded: b64) {
                        let mime = (item["mime_type"] as? String) ?? (item["mimeType"] as? String) ?? "image/png"
                        lastImage = (imgData, mime)
                    } else if type == "text", let text = item["text"] as? String {
                        textNotes.append(text)
                    }
                }
            }
        }

        // Fallback for flat `outputs` shape used by some preview builds
        if lastImage == nil, let outputs = root["outputs"] as? [[String: Any]] {
            for item in outputs {
                let type = (item["type"] as? String)?.lowercased()
                if type == "image",
                   let b64 = item["data"] as? String,
                   let imgData = Data(base64Encoded: b64) {
                    let mime = (item["mime_type"] as? String) ?? (item["mimeType"] as? String) ?? "image/png"
                    lastImage = (imgData, mime)
                } else if type == "text", let text = item["text"] as? String {
                    textNotes.append(text)
                }
            }
        }

        guard let found = lastImage else {
            throw ProviderError.noImageReturned(textNotes.joined(separator: " "))
        }
        return GeneratedImage(
            data: found.data,
            mimeType: found.mime,
            textNote: textNotes.isEmpty ? nil : textNotes.joined(separator: "\n")
        )
    }

    private func parseGenerateContentImage(from data: Data) throws -> GeneratedImage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw ProviderError.invalidResponse("Missing candidates[0].content.parts in generateContent response.")
        }

        var textNotes: [String] = []
        var lastImage: (data: Data, mime: String)?

        for part in parts {
            if let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any]),
               let b64 = inline["data"] as? String,
               let imgData = Data(base64Encoded: b64) {
                let mime = (inline["mimeType"] as? String) ?? (inline["mime_type"] as? String) ?? "image/png"
                lastImage = (imgData, mime)
            } else if let text = part["text"] as? String {
                textNotes.append(text)
            }
        }

        guard let found = lastImage else {
            throw ProviderError.noImageReturned(textNotes.joined(separator: " "))
        }
        return GeneratedImage(
            data: found.data,
            mimeType: found.mime,
            textNote: textNotes.isEmpty ? nil : textNotes.joined(separator: "\n")
        )
    }
}
