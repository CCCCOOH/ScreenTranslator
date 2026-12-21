import SwiftUI
import AppKit

struct MenuBarPopoverView: View {
    @ObservedObject var settings: AppSettings
    let onStartCapture: () -> Void
    let onStartFullScreenScan: () -> Void
    let onQuit: () -> Void

    @State private var selectedTab: Int = 0
    @State private var showSavePresetAlert: Bool = false
    @State private var newPresetName: String = ""
    @State private var showAPIKey: Bool = false
    @State private var testStatus: String?
    @State private var isTesting: Bool = false
    @State private var testSucceeded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("语境截图翻译")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("框选 \(settings.hotkeyDisplayString) · 全屏 \(settings.wordHotkeyDisplayString)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(0)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button(action: onStartFullScreenScan) {
                        HStack(spacing: 3) {
                            Image(systemName: "text.word.spacing")
                                .font(.system(size: 10, weight: .semibold))
                            Text("点词")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("全屏识别单词/句子 (\(settings.wordHotkeyDisplayString))")

                    Button(action: onStartCapture) {
                        HStack(spacing: 3) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 11, weight: .semibold))
                            Text("截图")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                    .help("区域框选翻译 (\(settings.hotkeyDisplayString))")
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            // Tabs
            Picker("", selection: $selectedTab) {
                Text("当前语境").tag(0)
                Text("API 与设置").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                if selectedTab == 0 {
                    contextTab
                } else {
                    settingsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Footer
            HStack {
                if !settings.apiKey.isEmpty || settings.apiBaseURL.contains("localhost") || settings.apiBaseURL.contains("127.0.0.1") {
                    Label(settings.model, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.green)
                        .lineLimit(1)
                } else {
                    Button(action: { selectedTab = 1 }) {
                        Label("请先填写 API Key", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("退出") {
                    onQuit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 392, height: 500)
    }

    private var contextTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("当前翻译背景")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(settings.activePresetName)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .clipShape(Capsule())
                }

                TextEditor(text: Binding(
                    get: { settings.contextPrompt },
                    set: { newValue in
                        settings.contextPrompt = newValue
                        if let match = settings.contextPresets.first(where: { $0.prompt == newValue }) {
                            settings.activePresetName = match.name
                        } else {
                            settings.activePresetName = "自定义"
                        }
                    }
                ))
                .font(.system(size: 12))
                .frame(height: 92)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(NSColor.textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )

                Text("例：我正在玩 Undertale，请结合游戏世界观与冷幽默口吻翻译。")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("快速预设")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(action: {
                        newPresetName = ""
                        showSavePresetAlert = true
                    }) {
                        Label("保存为预设", systemImage: "plus.circle")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
                }

                FlowChipsView(presets: settings.contextPresets, activeName: settings.activePresetName) { preset in
                    settings.applyPreset(preset)
                } onDelete: { preset in
                    settings.deletePreset(preset)
                }
            }

            if showSavePresetAlert {
                HStack(spacing: 6) {
                    TextField("预设名称（如：空洞骑士）", text: $newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Button("保存") {
                        settings.saveCurrentAsPreset(name: newPresetName)
                        showSavePresetAlert = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("取消") {
                        showSavePresetAlert = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var settingsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("快速填入接口")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AppSettings.providerPresets) { preset in
                            Button(preset.name) {
                                settings.apiBaseURL = preset.baseURL
                                settings.model = preset.defaultModel
                                testStatus = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Base URL（OpenAI 兼容）")
                    .font(.system(size: 11, weight: .medium))
                TextField("https://api.openai.com/v1", text: $settings.apiBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("API Key")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button(showAPIKey ? "隐藏" : "显示") {
                        showAPIKey.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundColor(.accentColor)
                }
                if showAPIKey {
                    TextField("sk-...", text: $settings.apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                } else {
                    SecureField("sk-...", text: $settings.apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("视觉模型名称")
                    .font(.system(size: 11, weight: .medium))
                TextField("gpt-4o-mini", text: $settings.model)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            HStack(spacing: 8) {
                Button(action: runConnectionTest) {
                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("测试连接")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isTesting)

                if let status = testStatus {
                    Text(status)
                        .font(.system(size: 10))
                        .foregroundColor(testSucceeded ? .green : .red)
                        .lineLimit(2)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("区域框选翻译快捷键")
                    .font(.system(size: 11, weight: .medium))
                HotkeyRecorderView(displayString: settings.hotkeyDisplayString) { keyCode, mods in
                    settings.updateHotkey(keyCode: keyCode, modifiers: mods)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("全屏点词 / 句子识别快捷键")
                    .font(.system(size: 11, weight: .medium))
                HotkeyRecorderView(displayString: settings.wordHotkeyDisplayString) { keyCode, mods in
                    settings.updateWordHotkey(keyCode: keyCode, modifiers: mods)
                }
            }

            Toggle("悬浮窗同时显示原文", isOn: $settings.showOriginalText)
                .font(.system(size: 11))
            Toggle("翻译后自动复制到剪贴板", isOn: $settings.autoCopyTranslation)
                .font(.system(size: 11))
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func runConnectionTest() {
        isTesting = true
        testStatus = nil
        Task {
            do {
                let reply = try await TranslationService.shared.testConnection(settings: settings)
                await MainActor.run {
                    isTesting = false
                    testSucceeded = true
                    testStatus = "连接成功：\(reply)"
                }
            } catch {
                await MainActor.run {
                    isTesting = false
                    testSucceeded = false
                    testStatus = error.localizedDescription
                }
            }
        }
    }
}

private struct FlowChipsView: View {
    let presets: [ContextPreset]
    let activeName: String
    let onSelect: (ContextPreset) -> Void
    let onDelete: (ContextPreset) -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 74), spacing: 6)
    ]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(presets) { preset in
                let isSelected = preset.name == activeName
                Button(action: { onSelect(preset) }) {
                    Text(preset.name)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.1))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isSelected ? Color.accentColor.opacity(0.8) : Color.clear, lineWidth: 1)
                        )
                        .foregroundColor(isSelected ? .accentColor : .primary)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("使用该预设") { onSelect(preset) }
                    Button("删除预设", role: .destructive) { onDelete(preset) }
                }
            }
        }
    }
}
