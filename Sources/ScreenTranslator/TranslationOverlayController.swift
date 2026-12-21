import AppKit
import SwiftUI

enum OverlayPhase {
    case loading
    case success(original: String, translation: String)
    case error(message: String)
}

final class OverlayViewModel: ObservableObject {
    @Published var phase: OverlayPhase = .loading
    @Published var contextLabel: String = ""
    @Published var isPinned: Bool = false
    @Published var copiedToast: Bool = false
    @Published var showOriginal: Bool = true
}

final class TranslationOverlayController {
    private let panel: OverlayPanel
    private let viewModel = OverlayViewModel()
    private var keyMonitor: Any?
    private var onRetranslate: (() -> Void)?
    private var onCloseCallback: (() -> Void)?

    init(onRetranslate: @escaping () -> Void, onClose: @escaping () -> Void = {}) {
        self.onRetranslate = onRetranslate
        self.onCloseCallback = onClose
        self.panel = OverlayPanel()

        let rootView = TranslationOverlayView(
            viewModel: viewModel,
            onCopy: { [weak self] in self?.copyTranslation() },
            onRetranslate: { [weak self] in self?.onRetranslate?() },
            onClose: { [weak self] in self?.hide() }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hostingView
    }

    func showLoading(near selectionRect: NSRect, contextLabel: String) {
        viewModel.phase = .loading
        viewModel.contextLabel = contextLabel
        viewModel.copiedToast = false
        viewModel.showOriginal = AppSettings.shared.showOriginalText

        let size = NSSize(width: min(max(selectionRect.width, 300), 460), height: 112)
        positionPanel(size: size, near: selectionRect)
        present()
    }

    func showResult(original: String, translation: String, near selectionRect: NSRect, contextLabel: String) {
        viewModel.phase = .success(original: original, translation: translation)
        viewModel.contextLabel = contextLabel
        viewModel.showOriginal = AppSettings.shared.showOriginalText

        if AppSettings.shared.autoCopyTranslation {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(translation, forType: .string)
            flashCopiedToast()
        }

        let preferredWidth = min(max(selectionRect.width, 320), 520)
        let estimatedHeight = estimateHeight(
            original: original,
            translation: translation,
            width: preferredWidth,
            showOriginal: viewModel.showOriginal
        )
        positionPanel(size: NSSize(width: preferredWidth, height: estimatedHeight), near: selectionRect)
        present()
    }

    func showError(message: String, near selectionRect: NSRect, contextLabel: String) {
        viewModel.phase = .error(message: message)
        viewModel.contextLabel = contextLabel
        let size = NSSize(width: min(max(selectionRect.width, 320), 440), height: 132)
        positionPanel(size: size, near: selectionRect)
        present()
    }

    func hide() {
        let wasVisible = panel.isVisible
        panel.orderOut(nil)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if wasVisible {
            onCloseCallback?()
        }
    }

    private func present() {
        panel.orderFrontRegardless()
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { // Esc
                    self?.hide()
                    return nil
                }
                return event
            }
        }
    }

    private func copyTranslation() {
        guard case .success(_, let translation) = viewModel.phase else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translation, forType: .string)
        flashCopiedToast()
    }

    private func flashCopiedToast() {
        viewModel.copiedToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            self?.viewModel.copiedToast = false
        }
    }

    private func estimateHeight(original: String, translation: String, width: CGFloat, showOriginal: Bool) -> CGFloat {
        let usableWidth = max(width - 32, 200)
        let fontSize = CGFloat(AppSettings.shared.overlayFontSize)
        let transFont = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let transRect = (translation as NSString).boundingRect(
            with: NSSize(width: usableWidth, height: 800),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: transFont]
        )

        var total: CGFloat = 54 + ceil(transRect.height) + 18
        if showOriginal && !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let origFont = NSFont.systemFont(ofSize: 12, weight: .regular)
            let origRect = (original as NSString).boundingRect(
                with: NSSize(width: usableWidth, height: 400),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: origFont]
            )
            total += ceil(origRect.height) + 18
        }
        return min(max(total, 118), 520)
    }

    private func positionPanel(size: NSSize, near rect: NSRect) {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let gap: CGFloat = 10
        var originX = rect.minX
        // Default: float just below the selected region
        var originY = rect.minY - size.height - gap

        // If not enough room below, float above the selected region
        if originY < visible.minY + 8 {
            originY = rect.maxY + gap
        }
        // If still off-screen vertically, center inside visible area
        if originY + size.height > visible.maxY - 8 {
            originY = max(visible.minY + 8, visible.maxY - size.height - 24)
        }

        // Clamp horizontally
        originX = min(max(originX, visible.minX + 8), visible.maxX - size.width - 8)

        panel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true, animate: true)
    }
}

private final class OverlayPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 200, y: 200, width: 340, height: 140),
            styleMask: [.nonactivatingPanel, .borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        self.level = .floating
        self.isFloatingPanel = true
        self.isMovableByWindowBackground = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.minSize = NSSize(width: 240, height: 90)
    }

    override var canBecomeKey: Bool { true }
}

private struct TranslationOverlayView: View {
    @ObservedObject var viewModel: OverlayViewModel
    @ObservedObject private var settings = AppSettings.shared

    let onCopy: () -> Void
    let onRetranslate: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top bar
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.accentColor)
                    Text(viewModel.contextLabel.isEmpty ? "通用语境" : viewModel.contextLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.12))
                .clipShape(Capsule())

                Spacer()

                if viewModel.copiedToast {
                    Text("已复制")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.green)
                        .transition(.opacity)
                }

                if case .success = viewModel.phase {
                    Button(action: { viewModel.showOriginal.toggle() }) {
                        Image(systemName: viewModel.showOriginal ? "text.bubble.fill" : "text.bubble")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(viewModel.showOriginal ? 0.9 : 0.45))
                    }
                    .buttonStyle(.plain)
                    .help("显示/隐藏原文")

                    Button(action: onRetranslate) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("用当前语境重新翻译")

                    Button(action: onCopy) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("复制译文")
                }

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("关闭 (Esc)")
            }

            // Content body
            switch viewModel.phase {
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                    Text("正在结合语境翻译…")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.vertical, 4)

            case .success(let original, let translation):
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(translation)
                            .font(.system(size: settings.overlayFontSize, weight: .medium))
                            .foregroundColor(.white)
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if viewModel.showOriginal && !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Divider()
                                .background(Color.white.opacity(0.16))
                            Text(original)
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.62))
                                .textSelection(.enabled)
                                .lineSpacing(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

            case .error(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button("重试") { onRetranslate() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Spacer()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.45)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }
}

private struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
