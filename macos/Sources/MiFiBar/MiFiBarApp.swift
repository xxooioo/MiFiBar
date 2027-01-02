import AppKit
import Combine
import MiFiBarCore
import SwiftUI

@main
struct MiFiBarMain {
    static func main() {
        // Keep native AppKit tooltips responsive (~0.8s) strictly within this process (in-memory default only).
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 800])

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        MainMenuBuilder.install()

        let delegate = StatusBarAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

/// Arrowless floating menu-bar panel (Magpie / Control Center style, no NSPopover triangle arrow).
private final class MenuBarPanel: NSPanel {
    var onEscapeKey: (() -> Void)?
    var onCloseCommand: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }

    override func performClose(_ sender: Any?) {
        onCloseCommand?()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(NSWindow.performClose(_:)) {
            return isVisible
        }
        return super.validateMenuItem(menuItem)
    }
}

@MainActor
final class StatusBarAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private enum StatusItemKeys {
        static let autosaveName = "com.mifibar.statusitem"
        static let preferredPosition = "NSStatusItem Preferred Position com.mifibar.statusitem"
        static let visible = "NSStatusItem Visible com.mifibar.statusitem"
        static let savedPositionBackup = "com.mifibar.savedStatusItemPosition"
    }

    private static let panelSize = NSSize(width: 380, height: 512)

    private let viewModel = MiFiViewModel()
    private var statusItem: NSStatusItem?
    private var panel: MenuBarPanel!
    private var hostingController: NSHostingController<PopoverRootView>!
    private var cancellables = Set<AnyCancellable>()
    private var globalClickMonitor: Any?
    private var appResignObserver: NSObjectProtocol?
    private var appBecomeActiveObserver: NSObjectProtocol?
    private var spaceChangeObserver: NSObjectProtocol?
    private var statusWindowMoveObserver: NSObjectProtocol?
    private var forceVisibleFromReopen = false
    private var isOpeningPanel = false
    private var reopenIgnoreDismissUntil: Date = .distantPast
    private var dockPollGeneration: UInt64 = 0
    private var lastStatusItemMidX: CGFloat?
    private var lastRenderedBars: Int?
    private var lastRenderedOnline: Bool?
    private var isSyncScheduled = false

    private var isPanelShown: Bool {
        panel?.isVisible == true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupPanel()
        viewModel.startMonitoring()
        bindViewModel()
        refreshStatusItemVisibility()

        let isSmokeRun = ProcessInfo.processInfo.environment["MIFIBAR_SMOKE_EXIT_AFTER"] != nil
        if !isSmokeRun {
            // Distinguish silent macOS Login-Item / session-restore startup from an explicit user launch
            // in Finder / Spotlight / Launchpad so manual launch always opens the panel.
            let ae = NSAppleEventManager.shared().currentAppleEvent
            let propKeyword = AEKeyword(0x7072_6474) // 'prdt' (keyAEPropData)
            let loginItemCode = DescType(0x6C67_6974) // 'lgit' (keyAELaunchedAsLogInItem)
            let isRestoredSession = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool) == false
            let isSilentLoginLaunch = isRestoredSession
                || (ae == nil)
                || (ae?.paramDescriptor(forKeyword: propKeyword)?.enumCodeValue == loginItemCode)
            if !isSilentLoginLaunch {
                _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            }
        }

        appBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.viewModel.syncLaunchAtLoginFromSystem()
            }
        }

        // Optional bounded smoke-test hook (0 network traffic while closed).
        if let rawSeconds = ProcessInfo.processInfo.environment["MIFIBAR_SMOKE_EXIT_AFTER"],
           let seconds = Double(rawSeconds), seconds > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                NSApp.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopDismissMonitors()
        if let activeObs = appBecomeActiveObserver {
            NotificationCenter.default.removeObserver(activeObs)
            appBecomeActiveObserver = nil
        }
        viewModel.stopMonitoring()
        snapshotPreferredPositionIfPresent()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Re-launching from Spotlight / Finder / Applications wakes the icon & opens the panel.
        // Guard against transient Finder/Spotlight focus bounce and wait until WindowServer finishes docking
        // the newly created NSStatusBarWindow (~120-160ms on macOS 15) so the panel anchors right under the icon.
        forceVisibleFromReopen = true
        reopenIgnoreDismissUntil = Date().addingTimeInterval(0.55)
        ensureStatusItemInstalled()
        activateApp()
        if isStatusItemButtonDocked() || isPanelShown {
            openPanel()
        } else {
            waitUntilStatusItemDockedThenOpen(remainingChecks: 25)
        }
        return true
    }

    private func isStatusItemButtonDocked() -> Bool {
        guard let button = statusItem?.button,
              let btnWindow = button.window,
              let screen = btnWindow.screen,
              btnWindow.occlusionState.contains(.visible) else {
            return false
        }
        let btnRectInWindow = button.convert(button.bounds, to: nil)
        let btnScreenRect = btnWindow.convertToScreen(btnRectInWindow)
        let screenFrame = screen.frame
        let visibleFrame = screen.visibleFrame
        return btnScreenRect.width > 0
            && btnScreenRect.midX >= screenFrame.minX
            && btnScreenRect.midX <= screenFrame.maxX
            && btnScreenRect.maxY >= (visibleFrame.maxY - 60.0)
            && btnScreenRect.minY <= (screenFrame.maxY + 50.0)
    }

    private func waitUntilStatusItemDockedThenOpen(remainingChecks: Int) {
        isOpeningPanel = true
        dockPollGeneration &+= 1
        let generation = dockPollGeneration
        pollStatusItemDocking(generation: generation, remainingChecks: remainingChecks)
    }

    private func pollStatusItemDocking(generation: UInt64, remainingChecks: Int) {
        guard generation == dockPollGeneration else { return }
        if isStatusItemButtonDocked() || remainingChecks <= 0 {
            if forceVisibleFromReopen {
                reopenIgnoreDismissUntil = max(reopenIgnoreDismissUntil, Date().addingTimeInterval(0.45))
            }
            activateApp()
            showAnchoredPanel()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            self?.pollStatusItemDocking(generation: generation, remainingChecks: remainingChecks - 1)
        }
    }

    @objc func openSettings(_ sender: Any?) {
        viewModel.isSettingsOpen = true
        if !isPanelShown {
            openPanel()
        }
    }

    private func activateApp() {
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Setup & Position-Preserving StatusItem Lifecycle

    private func setupPanel() {
        let rootView = PopoverRootView(viewModel: viewModel)
        let hc = NSHostingController(rootView: rootView)
        hc.sizingOptions = []
        hc.preferredContentSize = Self.panelSize
        hc.view.wantsLayer = true
        hc.view.layer?.backgroundColor = NSColor.clear.cgColor
        hostingController = hc

        let p = MenuBarPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovable = false
        p.canHide = false
        p.hidesOnDeactivate = false
        p.contentViewController = hc
        p.setContentSize(Self.panelSize)
        p.delegate = self
        p.onEscapeKey = { [weak self, weak p] in
            guard let self else { return }
            if self.viewModel.isSettingsOpen {
                p?.makeFirstResponder(nil)
                AsciiInputSourceGuard.shared.restoreImmediatelyIfNeeded()
                self.viewModel.isSettingsOpen = false
            } else {
                self.closePanel()
            }
        }
        p.onCloseCommand = { [weak self] in
            self?.closePanel()
        }
        panel = p
        applyPanelAppearance(viewModel.appearance)
    }

    private func snapshotPreferredPositionIfPresent() {
        let defaults = UserDefaults.standard
        if let currentPos = defaults.object(forKey: StatusItemKeys.preferredPosition) as? Double {
            defaults.set(currentPos, forKey: StatusItemKeys.savedPositionBackup)
        }
    }

    private func ensureStatusItemInstalled() {
        guard statusItem == nil else {
            refreshStatusItemIcon()
            return
        }

        let defaults = UserDefaults.standard
        // Clear any legacy `Visible = 0` tombstone from `setVisible:NO` so `autosaveName` never clears position on init.
        defaults.removeObject(forKey: StatusItemKeys.visible)

        if let existingPos = defaults.object(forKey: StatusItemKeys.preferredPosition) as? Double {
            defaults.set(existingPos, forKey: StatusItemKeys.savedPositionBackup)
        } else if let backedUpPos = defaults.object(forKey: StatusItemKeys.savedPositionBackup) as? Double {
            defaults.set(backedUpPos, forKey: StatusItemKeys.preferredPosition)
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = StatusItemKeys.autosaveName
        statusItem = item

        if let button = item.button {
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.toolTip = "MiFiBar"
        }

        refreshStatusItemIcon()
    }

    private func tearDownStatusItemPreservingPosition() {
        guard let item = statusItem else { return }
        snapshotPreferredPositionIfPresent()
        let savedBackup = UserDefaults.standard.object(forKey: StatusItemKeys.savedPositionBackup) as? Double
        statusItem = nil
        lastRenderedBars = nil
        lastRenderedOnline = nil
        if isPanelShown {
            closePanel()
        }
        NSStatusBar.system.removeStatusItem(item)

        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: StatusItemKeys.visible)
        if let savedBackup {
            defaults.set(savedBackup, forKey: StatusItemKeys.preferredPosition)
        }
    }

    private func bindViewModel() {
        viewModel.objectWillChange
            .sink { [weak self] _ in
                guard let self, !self.isSyncScheduled else { return }
                self.isSyncScheduled = true
                // Coalesce multiple @Published updates within the same turn into a single main-queue sync
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isSyncScheduled = false
                    self.syncFromViewModel()
                }
            }
            .store(in: &cancellables)
    }

    private func syncFromViewModel() {
        applyPanelAppearance(viewModel.appearance)
        refreshStatusItemVisibility()
        refreshStatusItemIcon()
    }

    private func applyPanelAppearance(_ mode: AppAppearance) {
        let target: NSAppearance? = {
            switch mode {
            case .system: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }()
        if panel?.appearance?.name != target?.name {
            panel?.appearance = target
        }
    }

    private func refreshStatusItemIcon() {
        guard let button = statusItem?.button else { return }
        let rawBars = viewModel.snapshot?.signalBars4 ?? (viewModel.isOnline ? 4 : 0)
        let clampedBars = max(0, min(4, rawBars))
        let onlineOrCached = viewModel.isOnline
            || (viewModel.isOnTargetNetwork && viewModel.snapshot != nil && !viewModel.hasPollFailedInCurrentEpoch)
        if button.image != nil,
           lastRenderedBars == clampedBars,
           lastRenderedOnline == onlineOrCached {
            return
        }
        lastRenderedBars = clampedBars
        lastRenderedOnline = onlineOrCached
        button.image = MenuBarIconRenderer.makeStatusBarImage(
            activeBars: clampedBars,
            isOnline: onlineOrCached
        )
        button.appearsDisabled = false
    }

    private func refreshStatusItemVisibility() {
        let desired = forceVisibleFromReopen || isOpeningPanel || isPanelShown || viewModel.shouldShowStatusItem
        if desired {
            ensureStatusItemInstalled()
        } else {
            tearDownStatusItemPreservingPosition()
        }
    }

    // MARK: - Panel Actions & Transient Dismiss Monitors

    @objc private func togglePanel(_ sender: AnyObject?) {
        snapshotPreferredPositionIfPresent()
        if isPanelShown {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        if isPanelShown {
            if let button = statusItem?.button {
                positionPanel(below: button)
            }
            activateApp()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        if statusItem == nil {
            ensureStatusItemInstalled()
        }
        if isStatusItemButtonDocked() {
            showAnchoredPanel()
        } else {
            waitUntilStatusItemDockedThenOpen(remainingChecks: 25)
        }
    }

    private func showAnchoredPanel() {
        dockPollGeneration &+= 1
        isOpeningPanel = false
        guard let button = statusItem?.button else {
            refreshStatusItemVisibility()
            return
        }
        positionPanel(below: button)
        if isPanelShown {
            activateApp()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        activateApp()

        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        startDismissMonitors()
        viewModel.popoverDidOpen()
        refreshStatusItemVisibility()
    }

    private func positionPanel(below button: NSStatusBarButton) {
        let width = Self.panelSize.width
        let height = Self.panelSize.height

        if let btnWindow = button.window,
           let screen = btnWindow.screen,
           btnWindow.occlusionState.contains(.visible) {
            let btnRectInWindow = button.convert(button.bounds, to: nil)
            let btnScreenRect = btnWindow.convertToScreen(btnRectInWindow)
            let screenFrame = screen.frame
            let visibleFrame = screen.visibleFrame

            // Newly created NSStatusBarWindow briefly reports `(0, 0)` before WindowServer docks it in the menu bar.
            let isDockedInMenuBar = btnScreenRect.width > 0
                && btnScreenRect.midX >= screenFrame.minX
                && btnScreenRect.midX <= screenFrame.maxX
                && btnScreenRect.maxY >= (visibleFrame.maxY - 60.0)
                && btnScreenRect.minY <= (screenFrame.maxY + 50.0)
            if isDockedInMenuBar {
                lastStatusItemMidX = btnScreenRect.midX
                let minX = screenFrame.minX + 8.0
                let maxX = screenFrame.maxX - width - 8.0
                let targetX = min(maxX, max(minX, round(btnScreenRect.midX - width * 0.5)))

                let menuBarBottomY = min(btnScreenRect.minY, visibleFrame.maxY)
                let targetY = round(menuBarBottomY - height - 6.0)
                panel.setFrame(NSRect(x: targetX, y: targetY, width: width, height: height), display: true)
                return
            }
        }

        lastStatusItemMidX = nil
        if let screen = NSScreen.main {
            let x = round(screen.frame.maxX - width - 16.0)
            let y = round(screen.visibleFrame.maxY - height - 6.0)
            panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
    }

    func closePanel() {
        dockPollGeneration &+= 1
        let hadOpenState = isPanelShown || isOpeningPanel || viewModel.isPopoverOpen || forceVisibleFromReopen
        isOpeningPanel = false
        forceVisibleFromReopen = false
        lastStatusItemMidX = nil
        guard hadOpenState else { return }
        stopDismissMonitors()
        if isPanelShown {
            panel.makeFirstResponder(nil)
            AsciiInputSourceGuard.shared.restoreImmediately()
            panel.orderOut(nil)
        }
        viewModel.popoverDidClose()
        refreshStatusItemVisibility()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard Date() >= reopenIgnoreDismissUntil else { return }
        if isPanelShown && !NSApp.isActive {
            closePanel()
        }
    }

    private func startDismissMonitors() {
        stopDismissMonitors()

        // Zero-permission mouse click monitor: closes panel immediately when clicking anywhere outside panel & status icon.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPanelShown else { return }
                let mouseLoc = NSEvent.mouseLocation
                if self.panel.frame.contains(mouseLoc) {
                    return
                }
                if let btnWin = self.statusItem?.button?.window, btnWin.frame.contains(mouseLoc) {
                    return
                }
                self.closePanel()
            }
        }

        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Date() >= self.reopenIgnoreDismissUntil else { return }
                self.closePanel()
            }
        }

        spaceChangeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closePanel()
            }
        }

        if let btnWin = statusItem?.button?.window {
            statusWindowMoveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: btnWin,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isPanelShown, let button = self.statusItem?.button, let win = button.window else { return }
                    let rect = win.convertToScreen(button.convert(button.bounds, to: nil))
                    if let prevMidX = self.lastStatusItemMidX, abs(rect.midX - prevMidX) < 0.5 {
                        return
                    }
                    self.positionPanel(below: button)
                }
            }
        }
    }

    private func stopDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let obs = appResignObserver {
            NotificationCenter.default.removeObserver(obs)
            appResignObserver = nil
        }
        if let spaceObs = spaceChangeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObs)
            spaceChangeObserver = nil
        }
        if let moveObs = statusWindowMoveObserver {
            NotificationCenter.default.removeObserver(moveObs)
            statusWindowMoveObserver = nil
        }
    }
}
