#if os(iOS)
    import SwiftUI

    /// Who made a model, from its name, the way the web app tells (`modelAuthors.ts`): a gateway's
    /// provider says who serves it, which for OpenRouter and the like is somebody else.
    struct ModelMaker: Hashable {
        /// The asset `mark.<id>` where we have the maker's logo; otherwise only its name.
        let id: String
        let name: String

        /// The mark for a model: its maker, or the provider where the name gives nothing away.
        static func of(model: String, provider: String) -> ModelMaker {
            let path = model.lowercased().split(separator: "/").map(String.init)
            let folder = path.count > 1 ? path[path.count - 2] : nil
            if let folder, let maker = known(folder) { return maker }
            let base = path.last ?? ""
            if let family = families.first(where: { base.range(of: $0.pattern, options: .regularExpression) != nil }) {
                return known(family.maker) ?? ModelMaker(id: family.maker, name: family.maker.capitalized)
            }
            if let maker = known(provider) { return maker }
            let name = folder ?? provider
            return ModelMaker(id: letters(name), name: name.capitalized)
        }

        /// A provider's own mark, such as OpenRouter's or GitHub's for Copilot.
        static func provider(slug: String, name: String) -> ModelMaker {
            known(slug) ?? known(name) ?? ModelMaker(id: letters(slug), name: name)
        }

        var asset: String? { Self.drawn.contains(id) ? "mark.\(id)" : nil }

        private static func letters(_ text: String) -> String {
            String(text.lowercased().filter { $0.isLetter || $0.isNumber })
        }

        private static func known(_ text: String) -> ModelMaker? {
            let key = letters(text)
            guard let maker = makers.first(where: { $0.id == key || $0.aliases.contains(key) }) else { return nil }
            return ModelMaker(id: maker.id, name: maker.name)
        }

        private static let drawn: Set<String> = [
            "anthropic", "deepseek", "github", "google", "huggingface", "meta", "microsoft", "minimax", "mistral",
            "moonshot", "nous", "nvidia", "openai", "opencode", "openrouter", "qwen", "vercel", "xai", "zai",
        ]

        private static let makers: [(id: String, name: String, aliases: Set<String>)] = [
            ("openai", "OpenAI", ["openaicodex", "openaiapi", "codex"]),
            ("anthropic", "Anthropic", ["claude", "claudecode"]),
            (
                "google", "Google",
                [
                    "gemini", "googlegemini", "googleaistudio", "googledeepmind", "deepmind", "vertex", "googlevertex",
                ]
            ),
            ("xai", "xAI", ["grok", "xaioauth"]),
            ("deepseek", "DeepSeek", ["deepseekai"]),
            ("qwen", "Qwen", ["alibaba", "alibabacloud", "dashscope", "qwenoauth", "alibabacodingplan"]),
            (
                "moonshot", "Moonshot AI",
                ["moonshotai", "kimi", "kimicoding", "kimiforcoding", "kimicodingcn"]
            ),
            ("zai", "Z.ai", ["zhipu", "zhipuai", "glm", "zaiorg", "thudm", "zaicodingplan"]),
            ("minimax", "MiniMax", ["minimaxai", "minimaxcn", "minimaxoauth"]),
            ("meta", "Meta", ["metallama", "llama"]),
            ("mistral", "Mistral", ["mistralai"]),
            ("nous", "Nous Research", ["nousresearch", "nousportal", "nousapi"]),
            ("nvidia", "NVIDIA", ["nim", "nvidianim"]),
            ("microsoft", "Microsoft", ["azure", "azurefoundry", "azureopenai"]),
            ("cohere", "Cohere", []),
            ("openrouter", "OpenRouter", []),
            ("opencode", "OpenCode", ["opencodego", "opencodezen", "zen"]),
            ("github", "GitHub", ["copilot", "githubcopilot", "copilotacp", "githubmodels"]),
            ("vercel", "Vercel", ["aigateway", "vercelaigateway"]),
            ("huggingface", "Hugging Face", ["hf"]),
        ]

        private static let families: [(maker: String, pattern: String)] = [
            ("openai", "^(gpt|chatgpt|codex|o[1-9])(?![a-z])"),
            ("anthropic", "^claude"),
            ("google", "^(gemini|gemma)"),
            ("xai", "^grok"),
            ("deepseek", "^deepseek"),
            ("qwen", "^(qwen|qwq|qvq)"),
            ("moonshot", "^(kimi|moonshot)"),
            ("zai", "^(glm|chatglm)"),
            ("minimax", "^minimax"),
            ("meta", "^llama"),
            ("mistral", "^(mistral|ministral|mixtral|codestral|devstral|magistral|pixtral)"),
            ("nous", "^(hermes|deephermes)"),
            ("nvidia", "^nemotron"),
            ("microsoft", "^phi-"),
            ("cohere", "^command-"),
            ("xiaomi", "^mimo"),
            ("stepfun", "^step-"),
            ("arcee", "^trinity"),
            ("amazon", "^nova-"),
            ("bytedance", "^(doubao|seed-)"),
            ("tencent", "^hunyuan"),
            ("ibm", "^granite"),
        ]
    }

    /// A maker's logo in its own colours, or its first letter where there's none. Decoration: what
    /// it stands beside, or the button's label, says the model.
    struct MakerMark: View {
        let maker: ModelMaker
        var size: CGFloat = 20

        var body: some View {
            Group {
                if let asset = maker.asset {
                    Image(asset, bundle: .module).resizable().scaledToFit()
                } else {
                    Text(verbatim: maker.name.first.map { String($0).uppercased() } ?? "?")
                        .font(.system(size: size * 0.6, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: size, height: size)
                        .background(Theme.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.28))
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
#endif
