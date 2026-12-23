import SwiftUI

/// Which provider logo goes beside a model's name: the desktop's rule (jarvis-app static/js/notchModelMarks.js,
/// logoKeyOf), over the same marks (Resources/ModelMarks-NOTICE.md). The desktop works out a model's `mark`
/// (core/model_marks.py) and sends it with the model; a model with no match gets no logo here, never a guessed one.
nonisolated enum ModelLogo {
    static let keys: Set<String> = [
        "claude",
        "cohere",
        "deepseek",
        "fireworks",
        "gemini",
        "grok",
        "groq",
        "huggingface",
        "kimi",
        "lmstudio",
        "meta",
        "microsoft",
        "minimax",
        "mistral",
        "nvidia",
        "ollama",
        "openai",
        "openrouter",
        "perplexity",
        "qwen",
        "together",
        "zhipu",
    ]

    private static let byWord: [(pattern: String, key: String)] = [
        ("claude|anthropic", "claude"),
        ("openai|codex|chatgpt|(^|[^a-z])gpt", "openai"),
        ("gemini|google|antigravity", "gemini"),
    ]

    /// The first of `fields` (provider, mark, model id, name, in that order) that says whose model it is.
    static func key(_ fields: String?...) -> String? {
        for case let word? in fields {
            if let hit = byWord.first(where: { word.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }) {
                return hit.key
            }
            if keys.contains(word) { return word }
        }
        return nil
    }

    /// The logo's own colour, as Home's usage pill draws it.
    static func tint(_ key: String?) -> Color {
        switch key {
        case "claude": Color(hex: 0xD97757)
        case "gemini": Color(hex: 0x7FA7E8)
        default: Palette.ink
        }
    }
}

extension ModelChoiceDTO {
    /// The provider logo beside this added model's name, or nil. The kind is the provider's word for the CLI kinds.
    nonisolated var logo: String? { ModelLogo.key(kind, mark, model, name) }
}

/// The logo itself, in the text's own colour so it reads on all three looks. Nothing when there is no logo; hidden from
/// VoiceOver because the name beside it says which model it is.
struct ModelLogoView: View {
    let key: String?
    var size: CGFloat = 14

    var body: some View {
        if let key {
            Image("model-\(key)")
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
