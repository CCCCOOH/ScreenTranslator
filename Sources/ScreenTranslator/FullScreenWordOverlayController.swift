import AppKit
import SwiftUI
import Vision
import CoreGraphics

enum FullScreenScanMode: String, CaseIterable {
    case word = "单词"
    case sentence = "句子"
}

struct RecognizedTokenItem: Identifiable {
    let id: UUID = UUID()
    let text: String
    let contextLine: String
    let rect: NSRect // View-local coordinates (origin bottom-left, matches AppKit screen size)
    let isSentence: Bool
}

enum PopupContentState {
    case loading
    case word(WordLookupResult)
    case sentence(String)
    case error(String)
}

final class FullScreenWordOverlayController {
    private var window: FullScreenScanWindow?
    private var hudWindow: ScanStatusHUDWindow?
    private var keyMonitor: Any?
    private var wordCache: [String: WordLookupResult] = [:]
    private var sentenceCache: [String: String] = [:]
    private var activeTask: Task<Void, Never>?
    private var isActive = false
    private var isScanning = false
    private var currentFullScreenText: String = ""
    private var currentScreenJPEG: Data?
    var onDismissRestoreFocus: (() -> Void)?

    func toggleOrStart() {
        if isActive {
            dismiss(restoreFocus: true)
        } else {
            startScan()
        }
    }

    private func showHUD(on screen: NSScreen, message: String, isError: Bool = false) {
        hideHUD()
        let hud = ScanStatusHUDWindow(screen: screen, message: message, isError: isError) { [weak self] in
            self?.hideHUD()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } onClose: { [weak self] in
            self?.hideHUD()
            self?.onDismissRestoreFocus?()
        }
        hudWindow = hud
        hud.orderFrontRegardless()
        if isError {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
                if self?.hudWindow === hud {
                    self?.hideHUD()
                }
            }
        }
    }

    private func hideHUD() {
        if let h = hudWindow {
            h.orderOut(nil)
            h.close()
            hudWindow = nil
        }
    }

    func startScan() {
        guard !isActive, !isScanning else { return }

        // Capture the screen where the mouse cursor currently is
        let mouseLoc = NSEvent.mouseLocation
        guard let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) })
            ?? NSScreen.main
            ?? NSScreen.screens.first else {
            return
        }
        guard let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first else {
            return
        }

        let screenRect = targetScreen.frame
        let cgX = screenRect.origin.x
        let cgY = primaryScreen.frame.height - screenRect.maxY
        let rectArg = String(format: "%.0f,%.0f,%.0f,%.0f", cgX, cgY, screenRect.width, screenRect.height)

        isScanning = true
        showHUD(on: targetScreen, message: "正在识别屏幕文字…", isError: false)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("screen_scan_\(UUID().uuidString).png")
            defer {
                try? FileManager.default.removeItem(at: tempURL)
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-t", "png", "-R", rectArg, tempURL.path]

            let doneSemaphore = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in
                doneSemaphore.signal()
            }

            do {
                try process.run()
            } catch {
                NSLog("Full-screen screencapture failed: %@", error.localizedDescription)
                DispatchQueue.main.async {
                    self?.isScanning = false
                    self?.showHUD(on: targetScreen, message: "截图启动失败：\(error.localizedDescription)", isError: true)
                }
                return
            }

            // Timeout after 6s so a blocked TCC permission dialog can never freeze the app
            if doneSemaphore.wait(timeout: .now() + 6.0) == .timedOut {
                process.terminate()
                DispatchQueue.main.async {
                    self?.isScanning = false
                    self?.showHUD(on: targetScreen, message: "截图等待超时，请检查录屏权限（删除旧项后重加）", isError: true)
                }
                return
            }

            guard process.terminationStatus == 0,
                  let rawData = try? Data(contentsOf: tempURL),
                  !rawData.isEmpty,
                  let image = NSImage(data: rawData),
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                DispatchQueue.main.async {
                    self?.isScanning = false
                    self?.showHUD(on: targetScreen, message: "未获取到屏幕图像，请检查录屏权限", isError: true)
                }
                return
            }

            let (words, sentences) = Self.recognizeTokens(in: cgImage, viewSize: screenRect.size)
            let fullText = sentences.map(\.text).joined(separator: "\n")
            let contextJPEG = Self.makeCompactJPEG(from: image, maxDimension: 1024, quality: 0.72)

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isScanning = false
                self.hideHUD()
                guard !self.isActive else { return }
                self.isActive = true
                self.currentFullScreenText = fullText
                self.currentScreenJPEG = contextJPEG

                let scanWindow = FullScreenScanWindow(
                    screen: targetScreen,
                    screenshot: image,
                    words: words,
                    sentences: sentences,
                    onSelectItem: { [weak self] item, completion in
                        self?.lookup(item: item, completion: completion)
                    },
                    onDismiss: { [weak self] in
                        self?.dismiss()
                    }
                )
                self.window = scanWindow
                scanWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)

                self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                    if event.keyCode == 53 { // Esc
                        self?.dismiss()
                        return nil
                    }
                    if event.keyCode == 48 { // Tab toggles 单词 / 句子 mode quickly!
                        self?.window?.toggleMode()
                        return nil
                    }
                    return event
                }
            }
        }
    }

    func dismiss(restoreFocus: Bool = true) {
        let wasActive = isActive
        activeTask?.cancel()
        activeTask = nil
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let w = window {
            w.orderOut(nil)
            w.close()
            window = nil
        }
        isActive = false
        currentFullScreenText = ""
        currentScreenJPEG = nil
        if restoreFocus && wasActive {
            onDismissRestoreFocus?()
        }
    }

    private func lookup(item: RecognizedTokenItem, completion: @escaping (PopupContentState) -> Void) {
        activeTask?.cancel()
        let settings = AppSettings.shared
        let contextKey = settings.contextPrompt
        let fullText = currentFullScreenText
        let screenJPEG = currentScreenJPEG

        if item.isSentence {
            let cacheKey = "\(item.text)|\(fullText)|\(contextKey)"
            if let cached = sentenceCache[cacheKey] {
                completion(.sentence(cached))
                return
            }
            completion(.loading)
            activeTask = Task {
                do {
                    let result = try await TranslationService.shared.translateText(
                        sentence: item.text,
                        fullScreenText: fullText,
                        screenImageJPEG: screenJPEG,
                        settings: settings
                    )
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.sentenceCache[cacheKey] = result.translation
                        completion(.sentence(result.translation))
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        completion(.error(error.localizedDescription))
                    }
                }
            }
        } else {
            let cacheKey = "\(item.text.lowercased())|\(item.contextLine)|\(fullText)|\(contextKey)"
            if let cached = wordCache[cacheKey] {
                completion(.word(cached))
                return
            }
            completion(.loading)
            activeTask = Task {
                do {
                    let result = try await TranslationService.shared.lookupWord(
                        word: item.text,
                        sentenceContext: item.contextLine,
                        fullScreenText: fullText,
                        screenImageJPEG: screenJPEG,
                        settings: settings
                    )
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self.wordCache[cacheKey] = result
                        completion(.word(result))
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        completion(.error(error.localizedDescription))
                    }
                }
            }
        }
    }

    private static func recognizeTokens(in cgImage: CGImage, viewSize: NSSize) -> ([RecognizedTokenItem], [RecognizedTokenItem]) {
        var wordItems: [RecognizedTokenItem] = []
        var sentenceItems: [RecognizedTokenItem] = []

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("Vision OCR failed: %@", error.localizedDescription)
            return ([], [])
        }

        guard let observations = request.results else {
            return ([], [])
        }

        let regex = try? NSRegularExpression(pattern: "[A-Za-z]+(?:['’][A-Za-z]+)*", options: [])

        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let rawLine = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawLine.isEmpty else { continue }

            // Only keep lines that contain at least one English letter
            guard rawLine.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")) != nil else {
                continue
            }

            // Clean leading game bullet markers like "* " for translation display
            let cleanSentence = rawLine.replacingOccurrences(of: #"^[\*\-•·]+\s*"#, with: "", options: .regularExpression)

            // 1. Line / Sentence bounding box
            let lineBox = obs.boundingBox
            let lineRect = NSRect(
                x: lineBox.origin.x * viewSize.width,
                y: lineBox.origin.y * viewSize.height,
                width: lineBox.size.width * viewSize.width,
                height: lineBox.size.height * viewSize.height
            ).insetBy(dx: -4, dy: -2)

            if lineRect.width >= 12 && lineRect.height >= 8 && !cleanSentence.isEmpty {
                sentenceItems.append(RecognizedTokenItem(
                    text: cleanSentence,
                    contextLine: cleanSentence,
                    rect: lineRect,
                    isSentence: true
                ))
            }

            // 2. Individual English word bounding boxes
            let fullString = candidate.string
            let nsRange = NSRange(fullString.startIndex..<fullString.endIndex, in: fullString)
            let matches = regex?.matches(in: fullString, options: [], range: nsRange) ?? []

            for match in matches {
                guard let swiftRange = Range(match.range, in: fullString) else { continue }
                let wordText = String(fullString[swiftRange])
                guard !wordText.isEmpty else { continue }

                if let box = try? candidate.boundingBox(for: swiftRange)?.boundingBox {
                    let wordRect = NSRect(
                        x: box.origin.x * viewSize.width,
                        y: box.origin.y * viewSize.height,
                        width: box.size.width * viewSize.width,
                        height: box.size.height * viewSize.height
                    ).insetBy(dx: -3, dy: -2)

                    if wordRect.width >= 6 && wordRect.height >= 6 {
                        wordItems.append(RecognizedTokenItem(
                            text: wordText,
                            contextLine: cleanSentence,
                            rect: wordRect,
                            isSentence: false
                        ))
                    }
                }
            }
        }

        return (wordItems, sentenceItems)
    }

    /// Downscales the captured screen to a compact JPEG so the VLM can understand full-screen visual context quickly.
    private static func makeCompactJPEG(from image: NSImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let rep = image.representations.first else { return nil }
        let width = CGFloat(rep.pixelsWide)
        let height = CGFloat(rep.pixelsHigh)
        let longest = max(width, height)
        guard longest > 0 else { return nil }

        let scale = min(1.0, maxDimension / longest)
        let targetW = max(1, Int((width * scale).rounded()))
        let targetH = max(1, Int((height * scale).rounded()))

        guard let newRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: newRep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()

        return newRep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

private final class FullScreenScanWindow: NSWindow {
    private let scanView: FullScreenScanView

    init(
        screen: NSScreen,
        screenshot: NSImage,
        words: [RecognizedTokenItem],
        sentences: [RecognizedTokenItem],
        onSelectItem: @escaping (RecognizedTokenItem, @escaping (PopupContentState) -> Void) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.scanView = FullScreenScanView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screenshot: screenshot,
            words: words,
            sentences: sentences,
            onSelectItem: onSelectItem,
            onDismiss: onDismiss
        )
        super.init(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        self.level = .screenSaver
        self.isOpaque = true
        self.backgroundColor = .black
        self.hasShadow = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
        self.contentView = scanView
    }

    func toggleMode() {
        scanView.toggleMode()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class FullScreenScanView: NSView {
    private let screenshot: NSImage
    private let words: [RecognizedTokenItem]
    private let sentences: [RecognizedTokenItem]
    private let onSelectItem: (RecognizedTokenItem, @escaping (PopupContentState) -> Void) -> Void
    private let onDismiss: () -> Void

    private var mode: FullScreenScanMode = .word
    private var hoveredID: UUID?
    private var selectedItem: RecognizedTokenItem?
    private var popupState: PopupContentState?
    private var trackingArea: NSTrackingArea?

    // Toolbar controls (drawn & hit-tested cleanly in view coords)
    private var wordBtnRect: NSRect = .zero
    private var sentenceBtnRect: NSRect = .zero
    private var closeBtnRect: NSRect = .zero

    private var activeItems: [RecognizedTokenItem] {
        mode == .word ? words : sentences
    }

    init(
        frame: NSRect,
        screenshot: NSImage,
        words: [RecognizedTokenItem],
        sentences: [RecognizedTokenItem],
        onSelectItem: @escaping (RecognizedTokenItem, @escaping (PopupContentState) -> Void) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.screenshot = screenshot
        self.words = words
        self.sentences = sentences
        self.onSelectItem = onSelectItem
        self.onDismiss = onDismiss
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func toggleMode() {
        setMode(mode == .word ? .sentence : .word)
    }

    private func setMode(_ newMode: FullScreenScanMode) {
        guard mode != newMode else { return }
        mode = newMode
        hoveredID = nil
        selectedItem = nil
        popupState = nil
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hit = activeItems.first(where: { $0.rect.contains(p) })?.id
        if hit != hoveredID {
            hoveredID = hit
            if wordBtnRect.contains(p) || sentenceBtnRect.contains(p) || closeBtnRect.contains(p) || hit != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)

        if closeBtnRect.contains(p) {
            onDismiss()
            return
        }
        if wordBtnRect.contains(p) {
            setMode(.word)
            return
        }
        if sentenceBtnRect.contains(p) {
            setMode(.sentence)
            return
        }

        if let item = activeItems.first(where: { $0.rect.contains(p) }) {
            selectedItem = item
            popupState = .loading
            needsDisplay = true

            let currentID = item.id
            onSelectItem(item) { [weak self] newState in
                guard let self = self, self.selectedItem?.id == currentID else { return }
                self.popupState = newState
                self.needsDisplay = true
            }
        } else {
            // Clicking empty background clears the popup first, or closes if none is open
            if selectedItem != nil {
                selectedItem = nil
                popupState = nil
                needsDisplay = true
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onDismiss()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // 1. Frozen screenshot background
        screenshot.draw(in: bounds)

        // Subtle dim wash so semi-transparent word/sentence boxes pop clearly
        NSColor(calibratedWhite: 0.0, alpha: 0.14).setFill()
        bounds.fill()

        // 2. Semi-transparent boxes around every detected word / sentence
        for item in activeItems {
            let isSelected = (item.id == selectedItem?.id)
            let isHovered = (item.id == hoveredID)
            let radius: CGFloat = mode == .word ? 4.5 : 7.0
            let path = NSBezierPath(roundedRect: item.rect, xRadius: radius, yRadius: radius)

            if isSelected {
                NSColor(calibratedRed: 0.16, green: 0.62, blue: 1.0, alpha: 0.36).setFill()
                path.fill()
                NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 0.98).setStroke()
                path.lineWidth = 2.0
                path.stroke()
            } else if isHovered {
                NSColor(calibratedRed: 0.22, green: 0.72, blue: 1.0, alpha: 0.28).setFill()
                path.fill()
                NSColor(calibratedRed: 0.55, green: 0.88, blue: 1.0, alpha: 0.92).setStroke()
                path.lineWidth = 1.6
                path.stroke()
            } else {
                NSColor(calibratedRed: 0.22, green: 0.72, blue: 1.0, alpha: 0.13).setFill()
                path.fill()
                NSColor(calibratedRed: 0.68, green: 0.90, blue: 1.0, alpha: 0.52).setStroke()
                path.lineWidth = 1.0
                path.stroke()
            }
        }

        // 3. Translation popup bubble directly ABOVE the clicked word/sentence
        if let item = selectedItem, let state = popupState {
            drawPopup(for: item, state: state)
        }

        // 4. Sleek floating top toolbar
        drawToolbar()
    }

    private func drawToolbar() {
        let countText = mode == .word ? "单词 \(words.count)" : "句子 \(sentences.count)"
        let title = "全屏识别 · \(countText)  •  Tab 切换模式  •  Esc / 右键退出"

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        let titleAttr = NSAttributedString(string: title, attributes: titleAttrs)
        let titleSize = titleAttr.size()

        let btnW: CGFloat = 54
        let btnH: CGFloat = 24
        let closeW: CGFloat = 56
        let totalW = titleSize.width + btnW * 2 + closeW + 52
        let barH: CGFloat = 38
        let barX = (bounds.width - totalW) / 2
        let barY = bounds.height - 58
        let barRect = NSRect(x: barX, y: barY, width: totalW, height: barH)

        let bg = NSBezierPath(roundedRect: barRect, xRadius: barH / 2, yRadius: barH / 2)
        NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.12, alpha: 0.88).setFill()
        bg.fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.2).setStroke()
        bg.lineWidth = 1
        bg.stroke()

        var cursorX = barX + 10

        // Word mode button
        wordBtnRect = NSRect(x: cursorX, y: barY + (barH - btnH) / 2, width: btnW, height: btnH)
        drawModeButton(rect: wordBtnRect, label: "单词", active: mode == .word)
        cursorX += btnW + 6

        // Sentence mode button
        sentenceBtnRect = NSRect(x: cursorX, y: barY + (barH - btnH) / 2, width: btnW, height: btnH)
        drawModeButton(rect: sentenceBtnRect, label: "句子", active: mode == .sentence)
        cursorX += btnW + 14

        // Status text
        titleAttr.draw(at: NSPoint(x: cursorX, y: barY + (barH - titleSize.height) / 2))
        cursorX += titleSize.width + 14

        // Close button
        closeBtnRect = NSRect(x: cursorX, y: barY + (barH - btnH) / 2, width: closeW, height: btnH)
        let closePath = NSBezierPath(roundedRect: closeBtnRect, xRadius: btnH / 2, yRadius: btnH / 2)
        NSColor(calibratedWhite: 1.0, alpha: 0.14).setFill()
        closePath.fill()
        let closeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let closeAttr = NSAttributedString(string: "退出", attributes: closeAttrs)
        let cs = closeAttr.size()
        closeAttr.draw(at: NSPoint(x: closeBtnRect.midX - cs.width / 2, y: closeBtnRect.midY - cs.height / 2))
    }

    private func drawModeButton(rect: NSRect, label: String, active: Bool) {
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        if active {
            NSColor(calibratedRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.95).setFill()
        } else {
            NSColor(calibratedWhite: 1.0, alpha: 0.12).setFill()
        }
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: active ? NSColor.white : NSColor.white.withAlphaComponent(0.75)
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let s = str.size()
        str.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
    }

    private func drawPopup(for item: RecognizedTokenItem, state: PopupContentState) {
        let padX: CGFloat = 14
        let padY: CGFloat = 10
        let maxW: CGFloat = item.isSentence ? min(max(item.rect.width, 320), 540) : 300
        let contentW = maxW - padX * 2

        var lines: [(NSAttributedString, CGFloat)] = []

        switch state {
        case .loading:
            let s = NSAttributedString(
                string: item.isSentence ? "正在结合语境翻译句子…" : "正在查词：\(item.text)…",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.9)
                ]
            )
            lines.append((s, 0))

        case .word(let info):
            let header = NSMutableAttributedString(
                string: info.word,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 14, weight: .bold),
                    .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 1.0)
                ]
            )
            if !info.phonetic.isEmpty {
                header.append(NSAttributedString(
                    string: "  \(info.phonetic)",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: NSColor.white.withAlphaComponent(0.6)
                    ]
                ))
            }
            if !info.pos.isEmpty {
                header.append(NSAttributedString(
                    string: "  \(info.pos)",
                    attributes: [
                        .font: NSFontManager.shared.convert(NSFont.systemFont(ofSize: 11), toHaveTrait: .italicFontMask),
                        .foregroundColor: NSColor(calibratedRed: 0.98, green: 0.84, blue: 0.45, alpha: 0.92)
                    ]
                ))
            }
            lines.append((header, 4))

            let meaningStr = NSAttributedString(
                string: info.meaning,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
            lines.append((meaningStr, info.note.isEmpty ? 0 : 4))

            if !info.note.isEmpty {
                let noteStr = NSAttributedString(
                    string: info.note,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                        .foregroundColor: NSColor.white.withAlphaComponent(0.72)
                    ]
                )
                lines.append((noteStr, 0))
            }

        case .sentence(let translation):
            let transStr = NSAttributedString(
                string: translation,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 15.5, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
            )
            lines.append((transStr, 4))

            let ctxTag = AppSettings.shared.activePresetName.isEmpty ? "通用语境" : AppSettings.shared.activePresetName
            let footerStr = NSAttributedString(
                string: "语境：\(ctxTag)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.85, blue: 1.0, alpha: 0.85)
                ]
            )
            lines.append((footerStr, 0))

        case .error(let msg):
            let errStr = NSAttributedString(
                string: msg,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.5, alpha: 1.0)
                ]
            )
            lines.append((errStr, 0))
        }

        // Measure dynamic bubble size
        var measuredW: CGFloat = 120
        var totalTextH: CGFloat = 0
        var heights: [CGFloat] = []

        for (attr, spacing) in lines {
            let rect = attr.boundingRect(
                with: NSSize(width: contentW, height: 600),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            let w = ceil(rect.width)
            let h = ceil(rect.height)
            measuredW = max(measuredW, min(w, contentW))
            heights.append(h)
            totalTextH += h + spacing
        }

        let bubbleW = measuredW + padX * 2
        let bubbleH = totalTextH + padY * 2

        // Position centered directly ABOVE the clicked word/sentence
        var bx = item.rect.midX - bubbleW / 2
        bx = min(max(bx, 12), bounds.width - bubbleW - 12)

        var by = item.rect.maxY + 10
        var showBelow = false
        if by + bubbleH > bounds.height - 68 {
            // Flip below if too close to top bar
            by = max(12, item.rect.minY - bubbleH - 10)
            showBelow = true
        }

        let bubbleRect = NSRect(x: bx, y: by, width: bubbleW, height: bubbleH)

        // Drop shadow + dark frosted background
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()

        let bubblePath = NSBezierPath(roundedRect: bubbleRect, xRadius: 11, yRadius: 11)
        NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.13, alpha: 0.94).setFill()
        bubblePath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor(calibratedRed: 0.42, green: 0.82, blue: 1.0, alpha: 0.55).setStroke()
        bubblePath.lineWidth = 1.2
        bubblePath.stroke()

        // Small pointer triangle toward the word box
        let arrowX = min(max(item.rect.midX, bx + 16), bx + bubbleW - 16)
        let arrow = NSBezierPath()
        if showBelow {
            arrow.move(to: NSPoint(x: arrowX - 7, y: bubbleRect.maxY))
            arrow.line(to: NSPoint(x: arrowX, y: bubbleRect.maxY + 7))
            arrow.line(to: NSPoint(x: arrowX + 7, y: bubbleRect.maxY))
        } else {
            arrow.move(to: NSPoint(x: arrowX - 7, y: bubbleRect.minY))
            arrow.line(to: NSPoint(x: arrowX, y: bubbleRect.minY - 7))
            arrow.line(to: NSPoint(x: arrowX + 7, y: bubbleRect.minY))
        }
        arrow.close()
        NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.13, alpha: 0.94).setFill()
        arrow.fill()

        // Draw lines top-down
        var cursorY = bubbleRect.maxY - padY
        for (i, (attr, spacing)) in lines.enumerated() {
            let h = heights[i]
            let drawRect = NSRect(x: bubbleRect.minX + padX, y: cursorY - h, width: measuredW, height: h)
            attr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            cursorY -= (h + spacing)
        }
    }
}

private final class ScanStatusHUDWindow: NSPanel {
    init(
        screen: NSScreen,
        message: String,
        isError: Bool,
        onOpenSettings: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        let w: CGFloat = isError ? 430 : 210
        let h: CGFloat = isError ? 52 : 44
        let x = screen.frame.midX - w / 2
        let y = screen.frame.maxY - 96

        super.init(
            contentRect: NSRect(x: x, y: y, width: w, height: h),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        self.level = .screenSaver
        self.sharingType = .none // Keep HUD visible to user, invisible to screencapture!
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.isReleasedWhenClosed = false

        let view = ScanStatusHUDView(
            message: message,
            isError: isError,
            onOpenSettings: onOpenSettings,
            onClose: onClose
        )
        self.contentView = NSHostingView(rootView: view)
    }
}

private struct ScanStatusHUDView: View {
    let message: String
    let isError: Bool
    let onOpenSettings: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.orange)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
            }

            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)

            if isError {
                Button("打开设置", action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.92))
        )
        .overlay(
            Capsule()
                .stroke(isError ? Color.orange.opacity(0.6) : Color.cyan.opacity(0.55), lineWidth: 1.2)
        )
    }
}
