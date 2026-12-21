import Foundation
import Combine
import Carbon.HIToolbox

struct ContextPreset: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var prompt: String
}

struct APIProviderPreset: Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let defaultModel: String
}

enum HotkeyFormatter {
    static func string(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(keyName(for: keyCode))
        return parts.joined()
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key\(keyCode)"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let providerPresets: [APIProviderPreset] = [
        APIProviderPreset(
            id: "openai",
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4o-mini"
        ),
        APIProviderPreset(
            id: "gemini",
            name: "Gemini",
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-2.5-flash"
        ),
        APIProviderPreset(
            id: "openrouter",
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "google/gemini-2.5-flash"
        ),
        APIProviderPreset(
            id: "siliconflow",
            name: "SiliconFlow",
            baseURL: "https://api.siliconflow.cn/v1",
            defaultModel: "Qwen/Qwen2.5-VL-72B-Instruct"
        ),
        APIProviderPreset(
            id: "ollama",
            name: "Ollama 本地",
            baseURL: "http://localhost:11434/v1",
            defaultModel: "qwen2.5vl:7b"
        )
    ]

    static let defaultPresets: [ContextPreset] = [
        ContextPreset(
            name: "通用",
            prompt: "准确、自然地将图中的文字翻译为简体中文，保留原有语气和格式。"
        ),
        ContextPreset(
            name: "Undertale",
            prompt: "我正在玩 Undertale（传说之下），请结合 Undertale 的世界观、幽默讽刺的旁白口吻和角色性格，将对话或旁白自然地翻译为简体中文。保留冷幽默、双关语和怪物世界语境。"
        ),
        ContextPreset(
            name: "游戏剧情",
            prompt: "我正在玩英文电子游戏，请根据画面和游戏语境，使用符合角色口吻的自然简体中文进行本地化翻译，避免生硬机翻。"
        ),
        ContextPreset(
            name: "漫画 / 小说",
            prompt: "这是漫画或小说对白，请结合画面氛围翻译为流畅、口语化、有表现力的简体中文。"
        ),
        ContextPreset(
            name: "技术文档",
            prompt: "这是技术文档或软件界面，请准确翻译为简体中文，专有名词和代码标识符保持原文或采用常见中文技术译名。"
        )
    ]

    private enum Keys {
        static let apiBaseURL = "apiBaseURL"
        static let apiKey = "apiKey"
        static let model = "model"
        static let contextPrompt = "contextPrompt"
        static let contextPresets = "contextPresets"
        static let activePresetName = "activePresetName"
        static let targetLanguage = "targetLanguage"
        static let showOriginalText = "showOriginalText"
        static let autoCopyTranslation = "autoCopyTranslation"
        static let overlayFontSize = "overlayFontSize"
        static let hotkeyKeyCode = "hotkeyKeyCode"
        static let hotkeyModifiers = "hotkeyModifiers"
        static let wordHotkeyKeyCode = "wordHotkeyKeyCode"
        static let wordHotkeyModifiers = "wordHotkeyModifiers"
    }

    private let defaults = UserDefaults.standard

    @Published var apiBaseURL: String {
        didSet { defaults.set(apiBaseURL, forKey: Keys.apiBaseURL) }
    }

    @Published var apiKey: String {
        didSet { defaults.set(apiKey, forKey: Keys.apiKey) }
    }

    @Published var model: String {
        didSet { defaults.set(model, forKey: Keys.model) }
    }

    @Published var contextPrompt: String {
        didSet { defaults.set(contextPrompt, forKey: Keys.contextPrompt) }
    }

    @Published var activePresetName: String {
        didSet { defaults.set(activePresetName, forKey: Keys.activePresetName) }
    }

    @Published var contextPresets: [ContextPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(contextPresets) {
                defaults.set(data, forKey: Keys.contextPresets)
            }
        }
    }

    @Published var targetLanguage: String {
        didSet { defaults.set(targetLanguage, forKey: Keys.targetLanguage) }
    }

    @Published var showOriginalText: Bool {
        didSet { defaults.set(showOriginalText, forKey: Keys.showOriginalText) }
    }

    @Published var autoCopyTranslation: Bool {
        didSet { defaults.set(autoCopyTranslation, forKey: Keys.autoCopyTranslation) }
    }

    @Published var overlayFontSize: Double {
        didSet { defaults.set(overlayFontSize, forKey: Keys.overlayFontSize) }
    }

    @Published var hotkeyKeyCode: UInt32 {
        didSet {
            defaults.set(Int(hotkeyKeyCode), forKey: Keys.hotkeyKeyCode)
            onHotkeyChanged?(hotkeyKeyCode, hotkeyModifiers)
        }
    }

    @Published var hotkeyModifiers: UInt32 {
        didSet {
            defaults.set(Int(hotkeyModifiers), forKey: Keys.hotkeyModifiers)
            onHotkeyChanged?(hotkeyKeyCode, hotkeyModifiers)
        }
    }

    @Published var wordHotkeyKeyCode: UInt32 {
        didSet {
            defaults.set(Int(wordHotkeyKeyCode), forKey: Keys.wordHotkeyKeyCode)
            onWordHotkeyChanged?(wordHotkeyKeyCode, wordHotkeyModifiers)
        }
    }

    @Published var wordHotkeyModifiers: UInt32 {
        didSet {
            defaults.set(Int(wordHotkeyModifiers), forKey: Keys.wordHotkeyModifiers)
            onWordHotkeyChanged?(wordHotkeyKeyCode, wordHotkeyModifiers)
        }
    }

    var onHotkeyChanged: ((UInt32, UInt32) -> Void)?
    var onWordHotkeyChanged: ((UInt32, UInt32) -> Void)?

    var hotkeyDisplayString: String {
        HotkeyFormatter.string(keyCode: hotkeyKeyCode, carbonModifiers: hotkeyModifiers)
    }

    var wordHotkeyDisplayString: String {
        HotkeyFormatter.string(keyCode: wordHotkeyKeyCode, carbonModifiers: wordHotkeyModifiers)
    }

    private init() {
        self.apiBaseURL = defaults.string(forKey: Keys.apiBaseURL) ?? "https://api.openai.com/v1"
        self.apiKey = defaults.string(forKey: Keys.apiKey) ?? ""
        self.model = defaults.string(forKey: Keys.model) ?? "gpt-4o-mini"
        self.contextPrompt = defaults.string(forKey: Keys.contextPrompt)
            ?? "我正在玩 Undertale（传说之下），请结合 Undertale 的世界观、幽默讽刺的旁白口吻和角色性格，将对话或旁白自然地翻译为简体中文。保留冷幽默、双关语和怪物世界语境。"
        self.activePresetName = defaults.string(forKey: Keys.activePresetName) ?? "Undertale"
        if let data = defaults.data(forKey: Keys.contextPresets),
           let decoded = try? JSONDecoder().decode([ContextPreset].self, from: data),
           !decoded.isEmpty {
            self.contextPresets = decoded
        } else {
            self.contextPresets = Self.defaultPresets
        }
        self.targetLanguage = defaults.string(forKey: Keys.targetLanguage) ?? "简体中文"
        self.showOriginalText = defaults.object(forKey: Keys.showOriginalText) as? Bool ?? true
        self.autoCopyTranslation = defaults.object(forKey: Keys.autoCopyTranslation) as? Bool ?? false
        let storedFontSize = defaults.double(forKey: Keys.overlayFontSize)
        self.overlayFontSize = storedFontSize > 0 ? storedFontSize : 16
        let storedKeyCode = defaults.object(forKey: Keys.hotkeyKeyCode) as? Int
        let storedMods = defaults.object(forKey: Keys.hotkeyModifiers) as? Int
        // Default global hotkey: Option + Shift + T (⌥⇧T)
        self.hotkeyKeyCode = UInt32(storedKeyCode ?? kVK_ANSI_T)
        self.hotkeyModifiers = UInt32(storedMods ?? (optionKey | shiftKey))

        let storedWordKeyCode = defaults.object(forKey: Keys.wordHotkeyKeyCode) as? Int
        let storedWordMods = defaults.object(forKey: Keys.wordHotkeyModifiers) as? Int
        // Default full-screen word-scan hotkey: Option + Shift + W (⌥⇧W)
        self.wordHotkeyKeyCode = UInt32(storedWordKeyCode ?? kVK_ANSI_W)
        self.wordHotkeyModifiers = UInt32(storedWordMods ?? (optionKey | shiftKey))
    }

    func applyPreset(_ preset: ContextPreset) {
        activePresetName = preset.name
        contextPrompt = preset.prompt
    }

    func saveCurrentAsPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = contextPresets.firstIndex(where: { $0.name == trimmed }) {
            contextPresets[idx].prompt = contextPrompt
        } else {
            contextPresets.append(ContextPreset(name: trimmed, prompt: contextPrompt))
        }
        activePresetName = trimmed
    }

    func deletePreset(_ preset: ContextPreset) {
        contextPresets.removeAll { $0.id == preset.id }
        if activePresetName == preset.name {
            activePresetName = "自定义"
        }
    }

    func updateHotkey(keyCode: UInt32, modifiers: UInt32) {
        hotkeyKeyCode = keyCode
        hotkeyModifiers = modifiers
    }

    func updateWordHotkey(keyCode: UInt32, modifiers: UInt32) {
        wordHotkeyKeyCode = keyCode
        wordHotkeyModifiers = modifiers
    }
}
