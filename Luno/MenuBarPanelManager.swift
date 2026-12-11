//
//  MenuBarPanelManager.swift
//  Luno
//
//  Manages the NSStatusItem (menu bar icon) and a custom borderless NSPanel
//  that drops down below it when clicked. The panel hosts a SwiftUI view
//  (CompanionPanelView) via NSHostingView. Uses the same NSPanel pattern as
//  FloatingSessionButton and GlobalPushToTalkOverlay for consistency.
//
//  The panel is non-activating so it does not steal focus from the user's
//  current app, and auto-dismisses when the user clicks outside.
//

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    static let lunoDismissPanel = Notification.Name("lunoDismissPanel")
    static let lunoPanelContentSizeChanged = Notification.Name("lunoPanelContentSizeChanged")
    static let lunoMenuPanelDidOpen = Notification.Name("lunoMenuPanelDidOpen")
    static let lunoHubDidOpen = Notification.Name("lunoHubDidOpen")
}

/// Custom NSPanel subclass that can become the key window even with
/// .nonactivatingPanel style, allowing text fields to receive focus.
private class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Escape closes the panel. The menu bar icon can hide behind the notch on
    /// a crowded menu bar, so clicking it can't be the only way out.
    override func cancelOperation(_ sender: Any?) {
        NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
    }
}

/// How tall the panel may be: from the menu bar down to the Dock.
@MainActor
final class MenuPanelLayout: ObservableObject {
    @Published var maximumHeight: CGFloat
    init(maximumHeight: CGFloat = .infinity) { self.maximumHeight = maximumHeight }
}

@MainActor
final class MenuBarPanelManager: NSObject {
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    // Only touched on the main thread. nonisolated(unsafe) lets deinit
    // remove them, which Swift 6 otherwise forbids for these types.
    nonisolated(unsafe) private var clickOutsideMonitor: Any?
    nonisolated(unsafe) private var dismissPanelObserver: NSObjectProtocol?
    nonisolated(unsafe) private var panelContentSizeObserver: NSObjectProtocol?

    private let companionManager: CompanionManager
    /// Option-click on the menu bar icon opens the latency debug panel.
    private let latencyDebugPanelController: LatencyDebugPanelController
    private let galleryWindowController = LunoGalleryWindowController()
    private let panelWidth: CGFloat = CompanionPanelView.panelWidth
    private let panelHeight: CGFloat = 380
    private let panelLayout = MenuPanelLayout()
    private let gapBelowMenuBar: CGFloat = 4
    nonisolated(unsafe) private var hubOpenObserver: NSObjectProtocol?

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        self.latencyDebugPanelController = LatencyDebugPanelController(listeningStatus: companionManager.listeningStatus,
                                                                       performance: companionManager.performance)
        super.init()
        createStatusItem()

        dismissPanelObserver = NotificationCenter.default.addObserver(
            forName: .lunoDismissPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, as requested above.
            MainActor.assumeIsolated {
                self?.hidePanel()
            }
        }

        hubOpenObserver = NotificationCenter.default.addObserver(
            forName: .lunoHubDidOpen,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // During permission setup the panel stays: it is where the grants are.
                guard let self, self.companionManager.allPermissionsGranted else { return }
                self.hidePanel()
            }
        }

        panelContentSizeObserver = NotificationCenter.default.addObserver(
            forName: .lunoPanelContentSizeChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { return }
                self.positionPanelBelowStatusItem()
            }
        }
    }

    deinit {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let observer = dismissPanelObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = panelContentSizeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = hubOpenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Status Item

    private func createStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        guard let button = statusItem?.button else { return }

        button.image = makeLunoMenuBarIcon()
        observeActivityForIcon()
        // Settings → General → Show in menu bar (the notch hub still opens Luno).
        LunoSettings.shared.$showInMenuBar
            .sink { [weak self] visible in self?.statusItem?.isVisible = visible }
            .store(in: &iconCancellables)
        button.toolTip = "Luno"
        button.action = #selector(statusItemClicked)
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    /// The mascot as a template image; it bounces and blinks while Luno is
    /// listening, thinking, answering or a helper is working.
    private func makeLunoMenuBarIcon() -> NSImage { LunoMenuBarIcon.image() }

    private var iconTimer: Timer?
    private var iconAnimationStart = Date()
    private var iconCancellables: Set<AnyCancellable> = []

    private func observeActivityForIcon() {
        Publishers.CombineLatest(companionManager.$voiceState, companionManager.agents.$jobs.map { $0.contains(where: \.isRunning) })
            .map { voiceState, helpersWorking in voiceState != .idle || helpersWorking }
            .removeDuplicates()
            .sink { [weak self] active in self?.setIconAnimating(active) }
            .store(in: &iconCancellables)
    }

    private func setIconAnimating(_ active: Bool) {
        iconTimer?.invalidate()
        iconTimer = nil
        guard active, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            statusItem?.button?.image = LunoMenuBarIcon.image()
            return
        }
        iconAnimationStart = Date()
        // 12 frames a second is enough for a menu bar icon and costs almost nothing.
        iconTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let time = Date().timeIntervalSince(self.iconAnimationStart)
                let bounce = CGFloat(abs(sin(time * 4.2)))
                self.statusItem?.button?.image = LunoMenuBarIcon.image(bounce: bounce, eyeOpenness: MascotPose.blinkOpenness(at: time * 1.6),
                                                                       squash: bounce < 0.15 ? 0.6 : 0)
            }
        }
    }

    /// Opens the panel automatically on app launch so the user sees
    /// permissions and the start button right away.
    func showPanelOnLaunch() {
        // Small delay so the status item has time to appear in the menu bar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.showPanel()
        }
    }

    /// Opens the panel when something outside the menu bar asks for it,
    /// such as a luno:// link.
    func showPanelFromExternalRequest() {
        showPanel()
    }

    @objc private func statusItemClicked() {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        // Right-click (or Control-click): the Demo Day menu.
        if NSApp.currentEvent?.type == .rightMouseUp || modifiers.contains(.control), let button = statusItem?.button {
            DemoMenu.show(from: button, demo: companionManager.demo)
            return
        }
        // Option + Shift + click opens the Luno Gallery (design review).
        if modifiers.contains(.option) && modifiers.contains(.shift) {
            galleryWindowController.show()
            return
        }
        if modifiers.contains(.option) {
            latencyDebugPanelController.toggle()
            return
        }
        if let panel, panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    // MARK: - Panel Lifecycle

    private func showPanel() {
        NotificationCenter.default.post(name: .lunoMenuPanelDidOpen, object: nil)
        updateMaximumHeight()
        if panel == nil {
            createPanel()
        }

        positionPanelBelowStatusItem()

        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        installClickOutsideMonitor()
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        removeClickOutsideMonitor()
    }

    private func createPanel() {
        let companionPanelView = CompanionPanelView(companionManager: companionManager, layout: panelLayout)
            .frame(width: panelWidth)

        let hostingView = NSHostingView(rootView: companionPanelView)
        hostingView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let menuBarPanel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        menuBarPanel.isFloatingPanel = true
        menuBarPanel.level = .floating
        menuBarPanel.isOpaque = false
        menuBarPanel.backgroundColor = .clear
        menuBarPanel.hasShadow = false
        menuBarPanel.hidesOnDeactivate = false
        menuBarPanel.isExcludedFromWindowsMenu = true
        menuBarPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        menuBarPanel.isMovableByWindowBackground = false
        menuBarPanel.titleVisibility = .hidden
        menuBarPanel.titlebarAppearsTransparent = true

        menuBarPanel.contentView = hostingView
        panel = menuBarPanel
    }

    private func updateMaximumHeight() {
        guard let buttonWindow = statusItem?.button?.window, let screen = buttonWindow.screen ?? NSScreen.main else { return }
        panelLayout.maximumHeight = max(buttonWindow.frame.minY - gapBelowMenuBar - screen.visibleFrame.minY - 8, panelHeight)
    }

    private func positionPanelBelowStatusItem() {
        guard let panel else { return }
        guard let buttonWindow = statusItem?.button?.window else { return }

        let statusItemFrame = buttonWindow.frame

        // Calculate the panel's content height from the hosting view's fitting size
        // so the panel snugly wraps the SwiftUI content instead of using a fixed height.
        let fittingSize = panel.contentView?.fittingSize ?? CGSize(width: panelWidth, height: panelHeight)
        let actualPanelHeight = min(fittingSize.height, panelLayout.maximumHeight)

        // Horizontally center the panel beneath the status item icon, on screen
        var panelOriginX = statusItemFrame.midX - (panelWidth / 2)
        if let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame {
            panelOriginX = min(max(panelOriginX, visible.minX), visible.maxX - panelWidth)
        }
        let panelOriginY = statusItemFrame.minY - actualPanelHeight - gapBelowMenuBar

        panel.setFrame(
            NSRect(x: panelOriginX, y: panelOriginY, width: panelWidth, height: actualPanelHeight),
            display: true
        )
    }

    // MARK: - Click Outside Dismissal

    /// Installs a global event monitor that hides the panel when the user clicks
    /// anywhere outside it — the same transient dismissal behavior as NSPopover.
    /// Uses a short delay so that system permission dialogs (triggered by Grant
    /// buttons in the panel) don't immediately dismiss the panel when they appear.
    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()

        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, let panel = self.panel else { return }

            // Check if the click is inside the status item button — if so, the
            // statusItemClicked handler will toggle the panel, so don't also hide.
            let clickLocation = NSEvent.mouseLocation
            if panel.frame.contains(clickLocation) {
                return
            }

            // Delay dismissal slightly to avoid closing the panel when
            // a system permission dialog appears (e.g. microphone access).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard panel.isVisible else { return }

                // If permissions aren't all granted yet, a system dialog
                // may have focus — don't dismiss during onboarding.
                if !self.companionManager.allPermissionsGranted && !NSApp.isActive {
                    return
                }

                self.hidePanel()
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }
}
