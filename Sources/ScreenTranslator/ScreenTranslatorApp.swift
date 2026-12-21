import AppKit
import SwiftUI

@main
struct ScreenTranslatorMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var hotkeyManager: GlobalHotkeyManager!
    private let captureManager = ScreenCaptureManager()
    private let fullScreenScanController = FullScreenWordOverlayController()
    private var overlayController: TranslationOverlayController!
    private var lastCapture: ScreenCaptureResult?
    private var previousApp: NSRunningApplication?
    private let settings = AppSettings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlayController = TranslationOverlayController(
            onRetranslate: { [weak self] in
                self?.retranslateLastCapture()
            },
            onClose: { [weak self] in
                self?.restorePreviousAppFocus()
            }
        )

        setupStatusItem()
        setupHotkey()
    }

    private func rememberFrontmostApp() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }
    }

    private func restorePreviousAppFocus() {
        guard let target = previousApp, !target.isTerminated else { return }
        previousApp = nil
        DispatchQueue.main.async {
            if #available(macOS 14.0, *) {
                target.activate()
            } else {
                target.activate(options: .activateIgnoringOtherApps)
            }
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "语境截图翻译")
            image?.isTemplate = true
            button.image = image
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        popover = NSPopover()
        popover.behavior = .transient
        let popoverSize = NSSize(width: 392, height: 500)
        popover.contentSize = popoverSize
        let hostingController = NSHostingController(
            rootView: MenuBarPopoverView(
                settings: settings,
                onStartCapture: { [weak self] in
                    self?.popover.performClose(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        self?.startCaptureAndTranslate()
                    }
                },
                onStartFullScreenScan: { [weak self] in
                    self?.popover.performClose(nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                        self?.startFullScreenScan()
                    }
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
        )
        hostingController.preferredContentSize = popoverSize
        popover.contentViewController = hostingController
    }

    private func setupHotkey() {
        hotkeyManager = GlobalHotkeyManager()
        hotkeyManager.register(
            id: 1,
            keyCode: settings.hotkeyKeyCode,
            carbonModifiers: settings.hotkeyModifiers,
            action: { [weak self] in
                self?.startCaptureAndTranslate()
            }
        )
        hotkeyManager.register(
            id: 2,
            keyCode: settings.wordHotkeyKeyCode,
            carbonModifiers: settings.wordHotkeyModifiers,
            action: { [weak self] in
                self?.startFullScreenScan()
            }
        )
        settings.onHotkeyChanged = { [weak self] keyCode, mods in
            self?.hotkeyManager.register(id: 1, keyCode: keyCode, carbonModifiers: mods)
        }
        settings.onWordHotkeyChanged = { [weak self] keyCode, mods in
            self?.hotkeyManager.register(id: 2, keyCode: keyCode, carbonModifiers: mods)
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            // Re-sync preferred content size right before showing so macOS anchors directly below the status bar icon
            let popoverSize = NSSize(width: 392, height: 500)
            popover.contentSize = popoverSize
            popover.contentViewController?.preferredContentSize = popoverSize
            NSApp.activate(ignoringOtherApps: true)
            button.window?.makeKeyAndOrderFront(nil)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func startCaptureAndTranslate() {
        rememberFrontmostApp()
        fullScreenScanController.dismiss(restoreFocus: false)
        if popover.isShown {
            popover.performClose(nil)
        }
        captureManager.beginSelection { [weak self] result in
            guard let self = self else { return }
            guard let capture = result else {
                // User cancelled selection — restore focus back to the game/app immediately
                self.restorePreviousAppFocus()
                return
            }
            self.lastCapture = capture
            self.translate(capture: capture)
        }
    }

    private func startFullScreenScan() {
        rememberFrontmostApp()
        if popover.isShown {
            popover.performClose(nil)
        }
        captureManager.cancelSelection()
        fullScreenScanController.onDismissRestoreFocus = { [weak self] in
            self?.restorePreviousAppFocus()
        }
        fullScreenScanController.toggleOrStart()
    }

    private func retranslateLastCapture() {
        guard let capture = lastCapture else { return }
        translate(capture: capture)
    }

    private func translate(capture: ScreenCaptureResult) {
        let contextLabel = settings.activePresetName.isEmpty ? "自定义语境" : settings.activePresetName
        overlayController.showLoading(near: capture.selectionRect, contextLabel: contextLabel)

        Task {
            do {
                let output = try await TranslationService.shared.translate(pngData: capture.pngData, settings: settings)
                await MainActor.run {
                    self.overlayController.showResult(
                        original: output.original,
                        translation: output.translation,
                        near: capture.selectionRect,
                        contextLabel: contextLabel
                    )
                }
            } catch {
                await MainActor.run {
                    self.overlayController.showError(
                        message: error.localizedDescription,
                        near: capture.selectionRect,
                        contextLabel: contextLabel
                    )
                }
            }
        }
    }
}
