import AppKit
import CoreGraphics

struct ScreenCaptureResult {
    let image: NSImage
    let pngData: Data
    let selectionRect: NSRect // AppKit global coordinates
}

final class ScreenCaptureManager {
    private var selectionWindows: [SelectionWindow] = []
    private var keyMonitor: Any?
    private var isSelecting = false
    private var completion: ((ScreenCaptureResult?) -> Void)?

    func beginSelection(completion: @escaping (ScreenCaptureResult?) -> Void) {
        guard !isSelecting else { return }
        isSelecting = true
        self.completion = completion

        NSCursor.crosshair.push()

        var windows: [SelectionWindow] = []
        for screen in NSScreen.screens {
            let window = SelectionWindow(screen: screen)
            window.onSelectionComplete = { [weak self] globalRect in
                self?.finishSelection(with: globalRect)
            }
            window.onCancel = { [weak self] in
                self?.cancelSelection()
            }
            window.makeKeyAndOrderFront(nil)
            windows.append(window)
        }
        selectionWindows = windows

        // Global local key monitor for Escape
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { // ESC
                self?.cancelSelection()
                return nil
            }
            return event
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    func cancelSelection() {
        guard isSelecting else { return }
        teardownOverlays()
        isSelecting = false
        let cb = completion
        completion = nil
        cb?(nil)
    }

    private func finishSelection(with globalRect: NSRect) {
        guard isSelecting else { return }
        teardownOverlays()
        isSelecting = false

        let cb = completion
        completion = nil

        // Ignore tiny accidental clicks
        guard globalRect.width >= 10, globalRect.height >= 10 else {
            cb?(nil)
            return
        }

        // Wait a tiny moment for the dimmed overlay windows to vanish from screen before capturing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Self.captureRegion(globalRect: globalRect)
                DispatchQueue.main.async {
                    cb?(result)
                }
            }
        }
    }

    private func teardownOverlays() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        NSCursor.pop()
        for window in selectionWindows {
            window.orderOut(nil)
            window.close()
        }
        selectionWindows.removeAll()
    }

    /// Converts AppKit global rect (origin bottom-left of primary screen) to CG rect (origin top-left)
    /// and captures it using `/usr/sbin/screencapture -x -t png -R x,y,w,h <file>`.
    private static func captureRegion(globalRect: NSRect) -> ScreenCaptureResult? {
        guard let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else {
            return nil
        }

        let cgX = globalRect.origin.x
        let cgY = primaryScreen.frame.height - globalRect.maxY
        let cgW = globalRect.width
        let cgH = globalRect.height

        let rectArg = String(format: "%.0f,%.0f,%.0f,%.0f", cgX, cgY, cgW, cgH)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("screen_translator_\(UUID().uuidString).png")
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
            NSLog("screencapture failed to launch: %@", error.localizedDescription)
            return nil
        }

        if doneSemaphore.wait(timeout: .now() + 5.0) == .timedOut {
            process.terminate()
            return nil
        }

        guard process.terminationStatus == 0,
              let rawData = try? Data(contentsOf: tempURL),
              !rawData.isEmpty,
              let image = NSImage(data: rawData) else {
            return nil
        }

        let optimizedData = downscalePNGIfNeeded(image: image, originalData: rawData, maxDimension: 1600)
        return ScreenCaptureResult(image: image, pngData: optimizedData, selectionRect: globalRect)
    }

    private static func downscalePNGIfNeeded(image: NSImage, originalData: Data, maxDimension: CGFloat) -> Data {
        guard let rep = image.representations.first else { return originalData }
        let width = CGFloat(rep.pixelsWide)
        let height = CGFloat(rep.pixelsHigh)
        let longest = max(width, height)
        guard longest > maxDimension, longest > 0 else {
            return originalData
        }

        let scale = maxDimension / longest
        let targetW = Int((width * scale).rounded())
        let targetH = Int((height * scale).rounded())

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
            return originalData
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: newRep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH))
        NSGraphicsContext.restoreGraphicsState()

        return newRep.representation(using: .png, properties: [:]) ?? originalData
    }
}

private final class SelectionWindow: NSWindow {
    var onSelectionComplete: ((NSRect) -> Void)?
    var onCancel: (() -> Void)?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        self.level = .screenSaver
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false

        let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onSelectionComplete = { [weak self] localRect in
            guard let self = self else { return }
            let globalRect = NSRect(
                x: self.frame.origin.x + localRect.origin.x,
                y: self.frame.origin.y + localRect.origin.y,
                width: localRect.width,
                height: localRect.height
            )
            self.onSelectionComplete?(globalRect)
        }
        view.onCancel = { [weak self] in
            self?.onCancel?()
        }
        self.contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

private final class SelectionView: NSView {
    var onSelectionComplete: ((NSRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?

    private var selectionRect: NSRect? {
        guard let start = startPoint, let current = currentPoint else { return nil }
        let x = min(start.x, current.x)
        let y = min(start.y, current.y)
        let w = abs(current.x - start.x)
        let h = abs(current.y - start.y)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        startPoint = point
        currentPoint = point
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        let rect = selectionRect
        startPoint = nil
        currentPoint = nil
        needsDisplay = true
        if let rect = rect {
            onSelectionComplete?(rect)
        } else {
            onCancel?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Translucent dark backdrop across the screen
        NSColor(calibratedWhite: 0.0, alpha: 0.28).setFill()
        bounds.fill()

        if let rect = selectionRect, rect.width > 1, rect.height > 1 {
            // Clear cutout inside the dragged selection
            NSColor.clear.setFill()
            rect.fill(using: .copy)

            // Crisp bright border
            let borderPath = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            borderPath.lineWidth = 2.0
            NSColor(calibratedRed: 0.29, green: 0.62, blue: 1.0, alpha: 0.95).setStroke()
            borderPath.stroke()

            // Size badge near top-left of selection
            let labelText = "\(Int(rect.width)) × \(Int(rect.height))"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: labelText, attributes: attrs)
            let textSize = attrStr.size()
            let badgeW = textSize.width + 12
            let badgeH = textSize.height + 6
            let badgeY = min(rect.maxY + 6, bounds.maxY - badgeH - 4)
            let badgeRect = NSRect(x: rect.minX, y: badgeY, width: badgeW, height: badgeH)

            let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5)
            NSColor(calibratedWhite: 0.08, alpha: 0.85).setFill()
            badgePath.fill()

            attrStr.draw(at: NSPoint(x: badgeRect.minX + 6, y: badgeRect.minY + 3))
        } else {
            // Subtle hint pill at top center before dragging
            let hint = "拖拽框选要翻译的区域  •  按 Esc 或右键取消"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: hint, attributes: attrs)
            let textSize = attrStr.size()
            let padX: CGFloat = 16
            let padY: CGFloat = 8
            let pillRect = NSRect(
                x: (bounds.width - textSize.width) / 2 - padX,
                y: bounds.height - 76,
                width: textSize.width + padX * 2,
                height: textSize.height + padY * 2
            )
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
            NSColor(calibratedWhite: 0.06, alpha: 0.78).setFill()
            pillPath.fill()
            NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
            pillPath.lineWidth = 1
            pillPath.stroke()
            attrStr.draw(at: NSPoint(x: pillRect.minX + padX, y: pillRect.minY + padY))
        }
    }
}
