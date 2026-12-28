import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    /// How long the label stays up after switching to a space (user-configurable).
    private static let durationKey = "labelDuration"
    private static let defaultDuration: TimeInterval = 0.75
    private static let durationChoices: [TimeInterval] = [0.5, 0.75, 1, 1.5, 2, 3]

    private var flashDuration: TimeInterval {
        get {
            let value = UserDefaults.standard.double(forKey: Self.durationKey)
            return value > 0 ? value : Self.defaultDuration
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.durationKey) }
    }
    private let fadeDuration: TimeInterval = 0.3

    private let store = NameStore()
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var pollTimer: Timer?

    /// Label window per desktop space, keyed by session space ID.
    private var windows: [UInt64: LabelWindow] = [:]
    /// Last known current space per display.
    private var currentByDisplay: [String: UInt64] = [:]
    private var spacesByID: [UInt64: SpaceInfo] = [:]

    private var pendingFades: [UInt64: DispatchWorkItem] = [:]
    private var interactionMonitor: Any?

    private var popover: NSPopover?
    private var appToReactivate: NSRunningApplication?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NameStore.migrateLegacySettings()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spacesChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(spacesChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        // Spaces can be added/removed in Mission Control without a notification; poll gently.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.reconcile()
        }

        hotKey = HotKey(keyCode: kVK_ANSI_N, modifiers: controlKey | optionKey) { [weak self] in
            self?.showRenamePopover()
        }

        reconcile()
    }

    @objc private func spacesChanged() {
        reconcile()
    }

    // MARK: - Space tracking

    private func reconcile() {
        guard let displays = SkyLight.displays() else {
            statusItem.button?.title = "Space: ?"
            return
        }

        let all = displays.flatMap(\.spaces)
        spacesByID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Drop windows for spaces that no longer exist.
        for (id, window) in windows where spacesByID[id].map({ $0.isFullscreen }) ?? true {
            removeWindow(id: id, window: window)
        }

        for display in displays {
            guard let screen = SkyLight.screen(forDisplayID: display.displayID) else { continue }
            let current = display.currentSpaceID

            for space in display.spaces where !space.isFullscreen {
                let text = name(for: space)
                if let window = windows[space.id] {
                    window.update(text: text, screen: screen)
                    // Keep it pinned to its own space (cheap no-op when already correct).
                    SkyLight.pin(window: window.windowNumber, to: space.id)
                } else if space.id == current || SkyLight.canMoveWindows {
                    createWindow(for: space, text: text, screen: screen, isCurrent: space.id == current)
                }
            }

            let previous = currentByDisplay[display.displayID]
            if let current, previous != current {
                currentByDisplay[display.displayID] = current
                // The space we left becomes visible in Mission Control: show its label.
                if let previous, let old = windows[previous] { setAlpha(old, 1, duration: 0) }
                if let new = windows[current] { flash(new) }
            }
        }

        updateStatusTitle()
    }

    private func createWindow(for space: SpaceInfo, text: String, screen: NSScreen, isCurrent: Bool) {
        let window = LabelWindow(spaceID: space.id, text: text, screen: screen)
        window.alphaValue = isCurrent ? 0 : 1
        window.orderFrontRegardless()
        if !SkyLight.pin(window: window.windowNumber, to: space.id), !isCurrent {
            // Couldn't move it off this space; don't leave a stray label here.
            window.close()
            return
        }
        windows[space.id] = window
    }

    private func removeWindow(id: UInt64, window: LabelWindow) {
        pendingFades.removeValue(forKey: id)?.cancel()
        window.orderOut(nil)
        window.close()
        windows[id] = nil
    }

    private func name(for space: SpaceInfo) -> String {
        store.name(for: space.key) ?? space.defaultName
    }

    private var activeSpace: SpaceInfo? {
        SkyLight.activeSpaceID().flatMap { spacesByID[$0] }
    }

    private func isCurrent(_ spaceID: UInt64) -> Bool {
        currentByDisplay.values.contains(spaceID)
    }

    private func updateStatusTitle() {
        let title = activeSpace.map { "Space: \(name(for: $0))" } ?? "Space: ?"
        if statusItem.button?.title != title { statusItem.button?.title = title }
    }

    // MARK: - Flash / fade

    private func flash(_ window: LabelWindow) {
        pendingFades.removeValue(forKey: window.spaceID)?.cancel()
        setAlpha(window, 1, duration: 0)

        let work = DispatchWorkItem { [weak self, weak window] in
            guard let self, let window else { return }
            self.fadeOut(window, duration: self.fadeDuration)
        }
        pendingFades[window.spaceID] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + flashDuration, execute: work)
        installInteractionMonitor()
    }

    private func fadeOut(_ window: LabelWindow, duration: TimeInterval) {
        pendingFades.removeValue(forKey: window.spaceID)?.cancel()
        // Only hide the label on the space you're looking at; elsewhere it feeds the thumbnails.
        if isCurrent(window.spaceID) { setAlpha(window, 0, duration: duration) }
        if pendingFades.isEmpty { removeInteractionMonitor() }
    }

    private func dismissFlashes() {
        for id in Array(pendingFades.keys) {
            if let window = windows[id] { fadeOut(window, duration: 0.12) }
        }
        removeInteractionMonitor()
    }

    private func setAlpha(_ window: NSWindow, _ alpha: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = max(duration, 0.001) // also cancels an in-flight fade
            window.animator().alphaValue = alpha
        }
    }

    /// Any click, scroll or keypress dismisses the label early.
    /// (Keypresses are only seen once Accessibility access is granted.)
    private func installInteractionMonitor() {
        guard interactionMonitor == nil else { return }
        interactionMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] _ in
            self?.dismissFlashes()
        }
    }

    private func removeInteractionMonitor() {
        if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
        interactionMonitor = nil
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        reconcile()

        if let space = activeSpace {
            let header = NSMenuItem(title: space.defaultName, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            let rename = NSMenuItem(title: "Rename This Space…", action: #selector(renameFromMenu), keyEquivalent: "n")
            rename.keyEquivalentModifierMask = [.control, .option]
            rename.target = self
            menu.addItem(rename)

            if store.name(for: space.key) != nil {
                let clear = NSMenuItem(title: "Clear Name", action: #selector(clearName), keyEquivalent: "")
                clear.target = self
                menu.addItem(clear)
            }
        } else {
            let item = NSMenuItem(title: "Couldn’t detect the current space", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        if !AXIsProcessTrusted() {
            let ax = NSMenuItem(title: "Allow Keypress to Dismiss Label…", action: #selector(requestAccessibility), keyEquivalent: "")
            ax.target = self
            menu.addItem(ax)
        }

        let durationMenu = NSMenu()
        for seconds in Self.durationChoices {
            let label = seconds == Self.defaultDuration
                ? "\(formatSeconds(seconds)) (default)"
                : formatSeconds(seconds)
            let item = NSMenuItem(title: label, action: #selector(setDuration(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = abs(seconds - flashDuration) < 0.001 ? .on : .off
            durationMenu.addItem(item)
        }
        let duration = NSMenuItem(title: "Label Duration", action: nil, keyEquivalent: "")
        duration.submenu = durationMenu
        menu.addItem(duration)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Space Labels", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func renameFromMenu() {
        // Let the menu finish closing before anchoring a popover to the same button.
        DispatchQueue.main.async { self.showRenamePopover() }
    }

    @objc private func clearName() {
        guard let space = activeSpace else { return }
        store.setName(nil, for: space.key)
        afterRename(space)
    }

    @objc private func setDuration(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        flashDuration = seconds
        // Preview the new duration on the current space.
        if let id = activeSpace?.id, let window = windows[id] { flash(window) }
    }

    private func formatSeconds(_ seconds: TimeInterval) -> String {
        let number = seconds == seconds.rounded() ? String(Int(seconds)) : String(seconds)
        return "\(number) sec"
    }

    @objc private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    // MARK: - Rename popover

    private func showRenamePopover() {
        reconcile()
        guard let space = activeSpace, let button = statusItem.button else { return }
        if let popover, popover.isShown { popover.close() }

        let controller = RenameViewController(
            initialName: store.name(for: space.key) ?? "",
            placeholder: space.defaultName
        )
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.delegate = self

        controller.onCommit = { [weak self, weak popover] newName in
            self?.store.setName(newName, for: space.key)
            popover?.close()
            self?.afterRename(space)
        }
        controller.onCancel = { [weak popover] in popover?.close() }

        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            appToReactivate = frontmost
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        self.popover = popover
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        appToReactivate?.activate()
        appToReactivate = nil
    }

    private func afterRename(_ space: SpaceInfo) {
        reconcile()
        if let window = windows[space.id] { flash(window) } // confirm the new name on screen
    }
}
