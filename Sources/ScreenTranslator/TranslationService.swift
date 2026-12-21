import Foundation

struct TranslationResult {
    let original: String
    let translation: String
}

struct WordLookupResult {
    let word: String
    let phonetic: String
    let pos: String
    let meaning: String
    let note: String
}

enum TranslationError: LocalizedError {
    case missingAPIKey
    case invalidBaseURL
    case httpError(statusCode: Int, detail: String)
    case emptyResponse
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "还没有配置 API Key，请点击菜单栏图标 → 设置中填写。"
        case .invalidBaseURL:
            return "API Base URL 格式不正确。"
        case .httpError(let code, let detail):
            let snippet = detail.prefix(200)
            return "接口请求失败 (HTTP \(code))：\(snippet)"
        case .emptyResponse:
            return "模型没有返回有效内容。"
        case .networkError(let msg):
            return "网络错误：\(msg)"
        }
    }
}

final class TranslationService {
    static let shared = TranslationService()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
    }

    private func chatCompletionsURL(from baseURL: String) -> URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        return URL(string: "\(trimmed)/chat/completions")
    }

    private func isLocalURL(_ baseURL: String) -> Bool {
        let lower = baseURL.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1")
    }

    func translate(pngData: Data, settings: AppSettings) async throws -> TranslationResult {
        let baseURL = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = chatCompletionsURL(from: baseURL) else {
            throw TranslationError.invalidBaseURL
        }

        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLocalURL(baseURL) {
            throw TranslationError.missingAPIKey
        }

        let base64Image = pngData.base64EncodedString()
        let contextText = settings.contextPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLang = settings.targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "简体中文"
            : settings.targetLanguage

        let systemPrompt = """
        你是一个精通多语言、游戏本地化和语境理解的屏幕截图翻译助手。
        你的任务是识别用户提供的截图中的文字，并将其自然、传神地翻译为\(targetLang)。

        请严格只输出一个 JSON 对象，不要附加 Markdown 代码块或任何额外说明，格式如下：
        {"original":"识别出的原文（保留必要的换行）","translation":"结合当前背景语境翻译后的\(targetLang)"}

        注意：
        1. 如果截图中有多个对话框或分行文字，请完整识别并通顺地组织译文。
        2. 严格贴合用户提供的“当前翻译背景”来选择措辞、人名/专有名词、语气和梗。
        3. 如果图中几乎没有文字，请在 translation 中简短说明“未检测到文字”。
        """

        let userInstruction: String
        if contextText.isEmpty {
            userInstruction = "请识别这张截图中的文字并翻译为\(targetLang)。"
        } else {
            userInstruction = "当前翻译背景：\n\(contextText)\n\n请根据以上背景语境，识别这张截图中的文字并翻译为\(targetLang)。"
        }

        let payload: [String: Any] = [
            "model": settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.2,
            "messages": [
                [
                    "role": "system",
                    "content": systemPrompt
                ],
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "text",
                            "text": userInstruction
                        ],
                        [
                            "type": "image_url",
                            "image_url": [
                                "url": "data:image/png;base64,\(base64Image)"
                            ]
                        ]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationError.networkError(error.localizedDescription)
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw TranslationError.networkError("无效的 HTTP 响应")
        }

        guard (200...299).contains(httpResp.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranslationError.httpError(statusCode: httpResp.statusCode, detail: body)
        }

        let content = try extractAssistantText(from: data)
        return parseTranslationOutput(content)
    }

    func testConnection(settings: AppSettings) async throws -> String {
        let baseURL = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = chatCompletionsURL(from: baseURL) else {
            throw TranslationError.invalidBaseURL
        }
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLocalURL(baseURL) {
            throw TranslationError.missingAPIKey
        }

        let payload: [String: Any] = [
            "model": settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "max_tokens": 16,
            "messages": [
                ["role": "user", "content": "请只回复：OK"]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw TranslationError.networkError("无效的 HTTP 响应")
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranslationError.httpError(statusCode: httpResp.statusCode, detail: body)
        }

        let text = try extractAssistantText(from: data)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func lookupWord(
        word: String,
        sentenceContext: String,
        fullScreenText: String = "",
        screenImageJPEG: Data? = nil,
        settings: AppSettings
    ) async throws -> WordLookupResult {
        let baseURL = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = chatCompletionsURL(from: baseURL) else {
            throw TranslationError.invalidBaseURL
        }
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLocalURL(baseURL) {
            throw TranslationError.missingAPIKey
        }

        let contextText = settings.contextPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLang = settings.targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "简体中文"
            : settings.targetLanguage

        let systemPrompt = """
        你是一个精通英语词汇、多模态画面理解与游戏/阅读语境的即时查词与解释助手。
        用户会给你：
        1. 整个屏幕的截图画面（观察角色、场景、氛围、UI 与所有文字）
        2. 屏幕上识别出的完整英文文本
        3. 用户点击的具体单词及所在行
        4. 当前背景语境

        请先综合理解整个屏幕的画面语义、角色情绪与完整对话上下文，再给出这个单词在当前场景下最贴切的\(targetLang)意思与简短解释。

        请严格只输出一个 JSON 对象，不要附加 Markdown 代码块或任何额外说明：
        {"word":"单词","phonetic":"音标（不确定可留空）","pos":"词性（如 n. / v. / adj. / prep.）","meaning":"结合画面与完整语境下最精准的中文意思","note":"结合当前画面和整段对话的简短解释/语气/双关（不超过35字，无则留空）"}
        """

        var userPrompt = "点击单词：\(word)\n所在行：\(sentenceContext)"
        if !fullScreenText.isEmpty {
            userPrompt += "\n全屏完整文字：\n\(fullScreenText)"
        }
        if !contextText.isEmpty {
            userPrompt += "\n当前背景语境：\(contextText)"
        }

        let userMessageContent: Any
        if let jpegData = screenImageJPEG {
            let b64 = jpegData.base64EncodedString()
            userMessageContent = [
                ["type": "text", "text": userPrompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            ]
        } else {
            userMessageContent = userPrompt
        }

        let payload: [String: Any] = [
            "model": settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.15,
            "max_tokens": 1024,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessageContent]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationError.networkError(error.localizedDescription)
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw TranslationError.networkError("无效的 HTTP 响应")
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranslationError.httpError(statusCode: httpResp.statusCode, detail: body)
        }

        let raw = try extractAssistantText(from: data)
        return parseWordOutput(raw, fallbackWord: word)
    }

    func translateText(
        sentence: String,
        fullScreenText: String = "",
        screenImageJPEG: Data? = nil,
        settings: AppSettings
    ) async throws -> TranslationResult {
        let baseURL = settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = chatCompletionsURL(from: baseURL) else {
            throw TranslationError.invalidBaseURL
        }
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty && !isLocalURL(baseURL) {
            throw TranslationError.missingAPIKey
        }

        let contextText = settings.contextPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLang = settings.targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "简体中文"
            : settings.targetLanguage

        let systemPrompt = """
        你是一个精通多模态画面理解与游戏本地化的英译中助手。
        用户会给你：整个屏幕的截图画面、屏幕上识别出的完整文本、当前背景语境，以及需要翻译的具体句子。
        请先理解整个屏幕的画面氛围、角色关系和完整对话语义，再将目标句子自然、传神地翻译为\(targetLang)。
        如有必要，可在译文下一行附一句极简括注（“注：……”说明语气/梗/语境，不超过30字）。
        请直接输出最终结果，不要附加引号或多余说明。
        """

        var userPrompt = "目标句子：\(sentence)"
        if !fullScreenText.isEmpty {
            userPrompt += "\n全屏完整文字：\n\(fullScreenText)"
        }
        if !contextText.isEmpty {
            userPrompt += "\n当前背景语境：\(contextText)"
        }

        let userMessageContent: Any
        if let jpegData = screenImageJPEG {
            let b64 = jpegData.base64EncodedString()
            userMessageContent = [
                ["type": "text", "text": userPrompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]
            ]
        } else {
            userMessageContent = userPrompt
        }

        let payload: [String: Any] = [
            "model": settings.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.2,
            "max_tokens": 1024,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessageContent]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationError.networkError(error.localizedDescription)
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw TranslationError.networkError("无效的 HTTP 响应")
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranslationError.httpError(statusCode: httpResp.statusCode, detail: body)
        }

        let raw = try extractAssistantText(from: data).trimmingCharacters(in: .whitespacesAndNewlines)
        return TranslationResult(original: sentence, translation: raw)
    }

    private func parseWordOutput(_ raw: String, fallbackWord: String) -> WordLookupResult {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let inner = lines.dropFirst()
                let trimmedLines = inner.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true
                    ? Array(inner.dropLast())
                    : Array(inner)
                cleaned = trimmedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let startIdx = cleaned.firstIndex(of: "{"),
           let endIdx = cleaned.lastIndex(of: "}") {
            let jsonSlice = String(cleaned[startIdx...endIdx])
            if let data = jsonSlice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let word = (obj["word"] as? String ?? fallbackWord).trimmingCharacters(in: .whitespacesAndNewlines)
                let phonetic = (obj["phonetic"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let pos = (obj["pos"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let meaning = (obj["meaning"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let note = (obj["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !meaning.isEmpty {
                    return WordLookupResult(word: word, phonetic: phonetic, pos: pos, meaning: meaning, note: note)
                }
            }
        }
        // Fallback: if a model returned truncated JSON, try extracting "meaning" safely instead of showing raw JSON
        if cleaned.hasPrefix("{") {
            if let regex = try? NSRegularExpression(pattern: #""meaning"\s*:\s*"([^"]+)"#),
               let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
               let range = Range(match.range(at: 1), in: cleaned) {
                let extracted = String(cleaned[range])
                if !extracted.isEmpty {
                    return WordLookupResult(word: fallbackWord, phonetic: "", pos: "", meaning: extracted, note: "")
                }
            }
            return WordLookupResult(word: fallbackWord, phonetic: "", pos: "", meaning: "返回内容被截断，请重试", note: "")
        }
        return WordLookupResult(word: fallbackWord, phonetic: "", pos: "", meaning: cleaned, note: "")
    }

    private func extractAssistantText(from data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw TranslationError.emptyResponse
        }

        if let text = message["content"] as? String {
            return text
        }
        if let parts = message["content"] as? [[String: Any]] {
            let combined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if !combined.isEmpty { return combined }
        }
        throw TranslationError.emptyResponse
    }

    private func parseTranslationOutput(_ raw: String) -> TranslationResult {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip markdown code fences if present
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let inner = lines.dropFirst().drop(while: { _ in false })
                let trimmedLines = inner.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true
                    ? Array(inner.dropLast())
                    : Array(inner)
                cleaned = trimmedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Attempt JSON parsing (even if wrapped in extra prose)
        if let startIdx = cleaned.firstIndex(of: "{"),
           let endIdx = cleaned.lastIndex(of: "}") {
            let jsonSlice = String(cleaned[startIdx...endIdx])
            if let data = jsonSlice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let original = (obj["original"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let translation = (obj["translation"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !translation.isEmpty {
                    return TranslationResult(original: original, translation: translation)
                }
            }
        }

        return TranslationResult(original: "", translation: cleaned)
    }
}
