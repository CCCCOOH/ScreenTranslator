<p align="center">
  <img src="assets/icon.svg" width="128" alt="ScreenTranslator Icon" />
</p>

<h1 align="center">语境截图翻译（ScreenTranslator）</h1>

<p align="center">
  一个轻量的 macOS 原生菜单栏 <strong>AI + 语境</strong> 全局截图翻译与点词工具。<br/>
  指哪翻哪，支持自定义游戏/阅读语境，译文直接悬浮显示在屏幕上。
</p>

## 功能特点

- **区域框选翻译（默认 `⌥⇧T`）**：按下全局快捷键像截图一样拖拽框选屏幕任意区域，调用视觉大模型识别并结合语境翻译为中文，**译文以暗色磨砂浮窗直接紧贴选区显示**（支持拖动、复制、显示/隐藏原文、一键重译、`Esc` 关闭）。
- **全屏点词 / 句子模式（默认 `⌥⇧W`）**：
  - 本地 `Vision` OCR 毫秒级识别屏幕上的所有英文，为每个**单词**套上半透明方框
  - 按 `Tab` 或点击顶部工具栏，零延迟切换 **「单词」↔「句子」** 模式
  - 点击任意单词/句子方框，直接在上方弹出气泡显示结合当前语境的中文释义（单词含音标、词性与语境简注，会话内自动缓存）
- **自定义翻译语境**：菜单栏点开即可输入“当前翻译背景”（例如：`我正在玩 Undertale，请结合游戏世界观与冷幽默口吻翻译`），内置 `通用` / `Undertale` / `游戏剧情` / `漫画 / 小说` / `技术文档` 预设，支持新增与右键删除。
- **自动归还焦点**：从全屏游戏（如 Undertale）或其他软件按下快捷键，关闭或退出浮窗后自动将焦点切回原应用。
- **兼容任意 OpenAI 接口**：内置 `OpenAI`、`Gemini`、`OpenRouter`、`SiliconFlow`、`Ollama 本地` 一键填入，支持“测试连接”。
- **双快捷键自定义录制**：两个模式的全局快捷键均可在设置中自由录制，无需辅助功能权限。

## 构建与打包

依赖：macOS 14+ 与 Apple Command Line Tools（`swiftc`）。

```bash
chmod +x build_app.sh
./build_app.sh
```

脚本会自动：
1. 使用 `swiftc` 编译 Release 二进制（arm64）
2. 从 `assets/icon.svg` 自动生成 `AppIcon.icns`
3. 打包并本地签名 `dist/ScreenTranslator.app`
4. 生成可分发安装包 `~/Downloads/ScreenTranslator.dmg`

运行：

```bash
open dist/ScreenTranslator.app
```

> 首次截图时，请在 **系统设置 → 隐私与安全性 → 录屏与系统录音** 中允许 `语境截图翻译`。如重新编译做了本地 ad-hoc 签名后截出空白画面，关掉再重新打开一次开关即可。

## 推荐接口配置

| 服务 | Base URL | 推荐模型 |
| --- | --- | --- |
| OpenAI | `https://api.openai.com/v1` | `gpt-4o-mini` |
| Gemini (OpenAI 兼容) | `https://generativelanguage.googleapis.com/v1beta/openai` | `gemini-2.5-flash` |
| OpenRouter | `https://openrouter.ai/api/v1` | `google/gemini-2.5-flash` |
| SiliconFlow | `https://api.siliconflow.cn/v1` | `Qwen/Qwen2.5-VL-72B-Instruct` |
| Ollama 本地 | `http://localhost:11434/v1` | `qwen2.5vl:7b`（无需 Key） |

## 许可证

MIT License
