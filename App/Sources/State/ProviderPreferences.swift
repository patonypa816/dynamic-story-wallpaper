import DynamicStoryCore
import Foundation

/// Curated Storyteller (LLM Director) provider presets plus open "Other (Custom)" endpoint support.
enum StorytellerPreset: String, CaseIterable, Identifiable, Sendable {
    case gemini
    case openai
    case deepseek
    case bailian
    case ark
    case other

    var id: String { rawValue }

    func displayName(in lang: AppLanguage) -> String {
        switch self {
        case .gemini:   return "Google Gemini"
        case .openai:   return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .bailian:  return lang.t("阿里云百炼（DashScope）", "Alibaba Bailian (DashScope)")
        case .ark:      return lang.t("火山方舟（豆包）", "Volcengine Ark (Doubao)")
        case .other:    return lang.t("其他（自定义兼容 API）", "Other (Custom OpenAI-Compatible)")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .gemini:   return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openai:   return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .bailian:  return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .ark:      return "https://ark.cn-beijing.volces.com/api/v3"
        case .other:    return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .gemini:   return "gemini-4-hydrogen"
        case .openai:   return "gpt-4o"
        case .deepseek: return "deepseek-chat"
        case .bailian:  return "qwen-plus"
        case .ark:      return "doubao-seed-1-6-250615"
        case .other:    return ""
        }
    }

    /// Fallback curated options shown before an API key is verified and live models are fetched.
    var fallbackModelOptions: [ProviderModelOption] {
        switch self {
        case .gemini:
            return [
                ProviderModelOption(id: "gemini-4-hydrogen", displayName: "Gemini 4 Hydrogen"),
                ProviderModelOption(id: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro"),
                ProviderModelOption(id: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash"),
            ]
        case .openai:
            return [
                ProviderModelOption(id: "gpt-4o", displayName: "GPT-4o"),
                ProviderModelOption(id: "gpt-4.1", displayName: "GPT-4.1"),
                ProviderModelOption(id: "gpt-4o-mini", displayName: "GPT-4o mini"),
            ]
        case .deepseek:
            return [
                ProviderModelOption(id: "deepseek-chat", displayName: "DeepSeek Chat"),
                ProviderModelOption(id: "deepseek-reasoner", displayName: "DeepSeek Reasoner"),
            ]
        case .bailian:
            return [
                ProviderModelOption(id: "qwen-plus", displayName: "Qwen Plus"),
                ProviderModelOption(id: "qwen-max", displayName: "Qwen Max"),
                ProviderModelOption(id: "qwen-turbo", displayName: "Qwen Turbo"),
            ]
        case .ark:
            return [
                ProviderModelOption(id: "doubao-seed-1-6-250615", displayName: "Doubao Seed 1.6"),
                ProviderModelOption(id: "doubao-1-5-pro-32k-250115", displayName: "Doubao 1.5 Pro"),
            ]
        case .other:
            return []
        }
    }
}

/// Curated Image Generation provider presets plus open "Other (Custom)" OpenAI-compatible gateway support.
enum ImageProviderPreset: String, CaseIterable, Identifiable, Sendable {
    case gemini
    case openai
    case other

    var id: String { rawValue }

    func displayName(in lang: AppLanguage) -> String {
        switch self {
        case .gemini: return "Google Gemini (Nano Banana)"
        case .openai: return "OpenAI Images (GPT Image)"
        case .other:  return lang.t("其他（自定义兼容生图 API）", "Other (Custom OpenAI-Compatible)")
        }
    }

    var credentialAccount: CredentialAccount {
        switch self {
        case .gemini: return .gemini
        case .openai: return .openai
        case .other:  return .customImage
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .gemini: return GeminiImageProvider.defaultBaseURL
        case .openai: return OpenAIImageProvider.defaultBaseURL
        case .other:  return ""
        }
    }

    var defaultModel: String {
        switch self {
        case .gemini: return GeminiImageProvider.defaultModel
        case .openai: return OpenAIImageProvider.defaultModel
        case .other:  return ""
        }
    }

    /// Fallback curated options shown before an API key is verified and live models are fetched.
    var fallbackModelOptions: [ProviderModelOption] {
        switch self {
        case .gemini:
            return [
                ProviderModelOption(id: GeminiImageProvider.defaultModel, displayName: "Nano Banana 2.1", isImageCapable: true),
                ProviderModelOption(id: "gemini-3-pro-image", displayName: "Gemini 3 Pro Image", isImageCapable: true),
                ProviderModelOption(id: "gemini-3.1-flash-image", displayName: "Gemini 3.1 Flash Image", isImageCapable: true),
            ]
        case .openai:
            return [
                ProviderModelOption(id: OpenAIImageProvider.defaultModel, displayName: "GPT Image 2", isImageCapable: true),
                ProviderModelOption(id: "gpt-image-2.5-flare", displayName: "GPT Image 2.5 Flare", isImageCapable: true),
            ]
        case .other:
            return []
        }
    }
}
