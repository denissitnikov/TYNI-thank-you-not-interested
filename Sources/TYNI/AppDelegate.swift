import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum ActionFixKind {
        case automationSettings(browserName: String)
        case jsFromAppleEvents(browserName: String)
        case copyUserscript
    }

    private static let soundDefaultsKey = "TYNISoundEffects"
    private static let holdKeyDefaultsKey = "TYNIHoldKey"

    private var statusItem: NSStatusItem!
    private let bridgeServer = BridgeServer()
    private let appleScriptBridge = AppleScriptBridge()
    private let hotkeyManager = HotkeyManager()
    private let microHUD = MicroHUD()

    private var connectionCount = 0
    private var zapCount = 0
    private var isPaused = false
    private var isBusy = false
    private var lastExecutionTime: Date = .distantPast
    private var pendingDontRecommendAt: Date?
    private var pendingDontRecommendTask: Task<Void, Never>?
    private var wsUnlockTask: Task<Void, Never>?
    private var currentFixKind: ActionFixKind?

    private var soundEffectsEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: Self.soundDefaultsKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: Self.soundDefaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.soundDefaultsKey)
        }
    }

    private let statusMenuItem = NSMenuItem(title: "Waiting for YouTube tab…", action: nil, keyEquivalent: "")
    private let statsMenuItem = NSMenuItem(title: "Zapped this session: 0", action: nil, keyEquivalent: "")
    private let actionFixMenuItem = NSMenuItem(title: "", action: #selector(handleActionFix), keyEquivalent: "")
    private let pauseMenuItem = NSMenuItem(title: "Pause TYNI", action: #selector(togglePause), keyEquivalent: "")
    private let holdKeyMenuItem = NSMenuItem(title: "Hold Key: ⌥ Option (Click to Zap)", action: #selector(toggleHoldKey), keyEquivalent: "")
    private let soundMenuItem = NSMenuItem(title: "Sound Effects", action: #selector(toggleSoundEffects), keyEquivalent: "")
    private let launchAtLoginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        setupBridge()
        setupHotkeys()
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingDontRecommendTask?.cancel()
        wsUnlockTask?.cancel()
        hotkeyManager.stop()
        bridgeServer.stop()
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let iconURL = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let image = NSImage(contentsOf: iconURL) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = false
            statusItem.button?.image = image
            statusItem.button?.title = ""
        } else {
            statusItem.button?.title = "😡"
        }
        statusItem.button?.toolTip = "TYNI — Thank You, Not Interested"

        let menu = NSMenu()
        statusMenuItem.isEnabled = false
        statsMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(statsMenuItem)

        actionFixMenuItem.target = self
        actionFixMenuItem.isHidden = true
        menu.addItem(actionFixMenuItem)

        menu.addItem(.separator())

        let notInterestedItem = NSMenuItem(
            title: "Trigger: Not Interested (⌃⌥X)",
            action: #selector(triggerNotInterested),
            keyEquivalent: ""
        )
        notInterestedItem.target = self
        menu.addItem(notInterestedItem)

        let dontRecommendItem = NSMenuItem(
            title: "Trigger: Don't Recommend Channel (⌃⌥D ×2)",
            action: #selector(triggerDontRecommend),
            keyEquivalent: ""
        )
        dontRecommendItem.target = self
        menu.addItem(dontRecommendItem)

        let undoItem = NSMenuItem(
            title: "Undo Last Zap (⌃⌥Z)",
            action: #selector(triggerUndo),
            keyEquivalent: ""
        )
        undoItem.target = self
        menu.addItem(undoItem)

        menu.addItem(.separator())

        pauseMenuItem.target = self
        pauseMenuItem.state = .off
        menu.addItem(pauseMenuItem)

        holdKeyMenuItem.target = self
        if let savedHold = UserDefaults.standard.string(forKey: Self.holdKeyDefaultsKey),
           let key = HotkeyManager.HoldKey(rawValue: savedHold) {
            hotkeyManager.holdKey = key
        }
        holdKeyMenuItem.title = "Hold Key: \(hotkeyManager.holdKey.symbol) (Click to Zap)"
        menu.addItem(holdKeyMenuItem)

        soundMenuItem.target = self
        soundMenuItem.state = soundEffectsEnabled ? .on : .off
        menu.addItem(soundMenuItem)

        menu.addItem(.separator())

        let copyScriptItem = NSMenuItem(
            title: "Copy Browser Userscript",
            action: #selector(copyUserscript),
            keyEquivalent: ""
        )
        copyScriptItem.target = self
        menu.addItem(copyScriptItem)

        let revealScriptItem = NSMenuItem(
            title: "Reveal Userscript in Finder",
            action: #selector(revealUserscript),
            keyEquivalent: ""
        )
        revealScriptItem.target = self
        menu.addItem(revealScriptItem)

        menu.addItem(.separator())

        launchAtLoginItem.target = self
        launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit TYNI", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func setupBridge() {
        bridgeServer.onConnectionCountChanged = { [weak self] count in
            guard let self else { return }
            self.connectionCount = count
            if !self.isPaused {
                self.statusMenuItem.title = count > 0
                    ? "Connected (\(count) YouTube tab\(count == 1 ? "" : "s"))"
                    : "Waiting for YouTube tab…"
            }
        }

        bridgeServer.onZapSucceeded = { [weak self] action in
            guard let self else { return }
            self.wsUnlockTask?.cancel()
            self.wsUnlockTask = nil
            self.isBusy = false
            self.lastExecutionTime = Date()
            if action == .undo {
                self.recordUndoSuccess()
            } else {
                self.recordZapSuccess(action: action, viaAppleEvents: false)
            }
        }

        bridgeServer.onZapFailed = { [weak self] _, detail in
            guard let self else { return }
            self.wsUnlockTask?.cancel()
            self.wsUnlockTask = nil
            self.isBusy = false
            self.handleJSFailureDetail(detail)
        }

        bridgeServer.start()
    }

    private func setupHotkeys() {
        hotkeyManager.onHotkey = { [weak self] action in
            self?.handleHotkey(action)
        }
        hotkeyManager.onHoldStateChanged = { [weak self] active in
            self?.handleHoldStateChanged(active)
        }
        hotkeyManager.onPointerMovedWhileHeld = { [weak self] in
            self?.microHUD.updatePositionNearMouse()
        }
        hotkeyManager.start()
    }

    private func handleHoldStateChanged(_ active: Bool) {
        guard !isPaused else {
            microHUD.hide()
            return
        }

        if active {
            microHUD.showPersistent("Click video → Not Interested", emoji: "😡")
            if connectionCount > 0 {
                bridgeServer.send(action: .enterZapMode)
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await self.appleScriptBridge.trigger(action: .enterZapMode)
                guard self.hotkeyManager.isHoldActive else {
                    _ = await self.appleScriptBridge.trigger(action: .exitZapMode)
                    return
                }
                switch result {
                case .zapModeOn, .zapModeOff, .busy:
                    self.clearActionFix()
                case .notOnYouTube, .unsupportedBrowser:
                    self.microHUD.hide()
                default:
                    self.handleAppleScriptResult(result, action: .enterZapMode)
                }
            }
        } else {
            microHUD.hide()
            if connectionCount > 0 {
                bridgeServer.send(action: .exitZapMode)
            } else {
                Task { @MainActor [weak self] in
                    _ = await self?.appleScriptBridge.trigger(action: .exitZapMode)
                }
            }
        }
    }

    private func handleHotkey(_ action: BridgeAction) {
        guard !isPaused else { return }

        if action == .dontRecommendChannel {
            let now = Date()
            if let firstTap = pendingDontRecommendAt {
                let elapsed = now.timeIntervalSince(firstTap)
                if elapsed < 0.08 {
                    return
                }
                if elapsed <= 0.70 {
                    pendingDontRecommendTask?.cancel()
                    pendingDontRecommendTask = nil
                    pendingDontRecommendAt = nil
                    dispatchAction(.dontRecommendChannel)
                    return
                }
            }

            pendingDontRecommendTask?.cancel()
            pendingDontRecommendAt = now
            performHaptic()
            microHUD.show("Press ⌃⌥D again to block channel", duration: 0.7)
            pendingDontRecommendTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled, let self else { return }
                self.pendingDontRecommendAt = nil
            }
            return
        }

        // Cancel any pending 2-tap confirmation if user pressed X or Z
        pendingDontRecommendTask?.cancel()
        pendingDontRecommendTask = nil
        pendingDontRecommendAt = nil

        guard !isBusy, Date().timeIntervalSince(lastExecutionTime) >= 0.14 else {
            return
        }

        dispatchAction(action)
    }

    private func dispatchAction(_ action: BridgeAction) {
        guard !isBusy else { return }
        isBusy = true

        if connectionCount > 0 {
            bridgeServer.send(action: action)
            wsUnlockTask?.cancel()
            // Safety unlock in case no tab responds (e.g. tab wasn't visible)
            wsUnlockTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled, let self else { return }
                self.isBusy = false
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.appleScriptBridge.trigger(action: action)
            self.isBusy = false
            self.lastExecutionTime = Date()
            self.handleAppleScriptResult(result, action: action)
        }
    }

    private func handleAppleScriptResult(_ result: AppleScriptBridge.ExecutionResult, action: BridgeAction) {
        switch result {
        case .triggered:
            clearActionFix()
            recordZapSuccess(action: action, viaAppleEvents: true)
        case .zapModeOn, .zapModeOff:
            clearActionFix()
        case .undone:
            clearActionFix()
            recordUndoSuccess()
        case .nothingToUndo:
            microHUD.show("Nothing to undo", duration: 0.9)
        case .notOnYouTube:
            statusMenuItem.title = "Frontmost tab is not YouTube"
            microHUD.show("Active tab is not YouTube", duration: 1.1)
        case .unsupportedBrowser:
            statusMenuItem.title = "Unsupported browser (use userscript)"
            setActionFix(.copyUserscript, title: "Copy Userscript for This Browser…")
            microHUD.show("Use Userscript for this browser", duration: 1.6)
        case .typingFieldFocused:
            break
        case .moveCursorFirst:
            microHUD.show("Move cursor to next video", duration: 0.9)
        case .busy:
            break
        case .noHoveredCard:
            microHUD.show("Hover a YouTube video first", duration: 1.0)
        case .noMenuButton:
            microHUD.show("No menu found on hovered item", duration: 1.1)
        case .permissionDenied(let browserName, _):
            statusMenuItem.title = "Automation permission denied (\(browserName))"
            setActionFix(.automationSettings(browserName: browserName), title: "Fix: Open Automation Privacy Settings…")
            microHUD.show("Allow Automation for \(browserName) in Settings", duration: 2.2)
        case .jsFromAppleEventsDisabled(let browserName):
            statusMenuItem.title = "Enable 'Allow JS from Apple Events' in \(browserName)"
            setActionFix(.jsFromAppleEvents(browserName: browserName), title: "Fix: Enable JS from Apple Events…")
            microHUD.show("Enable 'Allow JS from Apple Events' in \(browserName)", duration: 2.4)
        case .error(let msg):
            statusMenuItem.title = "Error: \(msg)"
            microHUD.show("Error: \(msg)", duration: 1.6)
        }
    }

    private func handleJSFailureDetail(_ detail: String?) {
        switch detail {
        case "typing_field":
            break
        case "move_cursor_first":
            microHUD.show("Move cursor to next video", duration: 0.9)
        case "nothing_to_undo":
            microHUD.show("Nothing to undo", duration: 0.9)
        case "no_hovered_card":
            microHUD.show("Hover a YouTube video first", duration: 1.0)
        case "no_menu_button", "menu_item_not_found":
            microHUD.show("Menu item not found on video", duration: 1.1)
        case "busy":
            break
        default:
            if let detail, !detail.isEmpty {
                microHUD.show(detail, duration: 1.2)
            }
        }
    }

    private func recordZapSuccess(action: BridgeAction, viaAppleEvents: Bool) {
        zapCount += 1
        statsMenuItem.title = "Zapped this session: \(zapCount)"
        if viaAppleEvents {
            statusMenuItem.title = "Active via Apple Events"
        }
        flashIcon()
        performHaptic()
        playSubtleSound()
        let label = (action == .dontRecommendChannel) ? "🚫 Channel blocked" : "✕ Not interested"
        microHUD.show(label, duration: 1.0)
    }

    private func recordUndoSuccess() {
        zapCount = max(0, zapCount - 1)
        statsMenuItem.title = "Zapped this session: \(zapCount)"
        performHaptic()
        playSubtleSound()
        microHUD.show("↩︎ Undone", duration: 1.0)
    }

    private func performHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func playSubtleSound() {
        guard soundEffectsEnabled else { return }
        if let sound = NSSound(named: NSSound.Name("Tink")) {
            sound.volume = 0.2
            sound.play()
        }
    }

    private func flashIcon() {
        guard let button = statusItem.button else { return }
        if button.image != nil {
            button.alphaValue = 0.45
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                self?.statusItem.button?.alphaValue = 1.0
            }
        } else {
            button.title = "💥"
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                self?.statusItem.button?.title = "😡"
            }
        }
    }

    private func setActionFix(_ kind: ActionFixKind, title: String) {
        currentFixKind = kind
        actionFixMenuItem.title = title
        actionFixMenuItem.isHidden = false
    }

    private func clearActionFix() {
        currentFixKind = nil
        actionFixMenuItem.isHidden = true
    }

    private func userscriptURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "youtube-bridge.user", withExtension: "js") {
            return bundled
        }
        let localFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/youtube-bridge.user.js")
        return FileManager.default.fileExists(atPath: localFallback.path) ? localFallback : nil
    }

    @objc private func triggerNotInterested() {
        dispatchAction(.notInterested)
    }

    @objc private func triggerDontRecommend() {
        dispatchAction(.dontRecommendChannel)
    }

    @objc private func triggerUndo() {
        dispatchAction(.undo)
    }

    @objc private func togglePause() {
        isPaused.toggle()
        hotkeyManager.isPaused = isPaused
        pauseMenuItem.state = isPaused ? .on : .off
        statusItem.button?.appearsDisabled = isPaused
        if isPaused {
            statusMenuItem.title = "Paused — hotkeys disabled"
            microHUD.show("TYNI Paused", duration: 1.0)
        } else {
            statusMenuItem.title = connectionCount > 0
                ? "Connected (\(connectionCount) YouTube tab\(connectionCount == 1 ? "" : "s"))"
                : "Waiting for YouTube tab…"
            microHUD.show("TYNI Resumed", duration: 1.0)
        }
    }

    @objc private func toggleSoundEffects() {
        soundEffectsEnabled.toggle()
        soundMenuItem.state = soundEffectsEnabled ? .on : .off
    }

    @objc private func handleActionFix() {
        guard let kind = currentFixKind else { return }
        switch kind {
        case .automationSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        case .jsFromAppleEvents(let browserName):
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Enable JavaScript from Apple Events in \(browserName)"
            if browserName.lowercased().contains("safari") {
                alert.informativeText = "In Safari: Settings → Advanced → Show features for web developers, then Developer → Allow JavaScript from Apple Events.\n\nOr use the browser userscript instead."
            } else {
                alert.informativeText = "In \(browserName): View → Developer → Allow JavaScript from Apple Events.\n\nOr use the browser userscript instead."
            }
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Copy Userscript Fallback")
            if alert.runModal() == .alertSecondButtonReturn {
                copyUserscript()
            }
        case .copyUserscript:
            copyUserscript()
        }
    }

    @objc private func toggleHoldKey() {
        let next: HotkeyManager.HoldKey = (hotkeyManager.holdKey == .option) ? .control : .option
        hotkeyManager.holdKey = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.holdKeyDefaultsKey)
        holdKeyMenuItem.title = "Hold Key: \(next.symbol) (Click to Zap)"
        microHUD.show("Hold \(next.symbol) + Click to Zap", duration: 1.2)
    }

    @objc private func copyUserscript() {
        guard let url = userscriptURL(), let contents = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(contents, forType: .string)
        microHUD.show("Userscript copied to clipboard", duration: 1.2)
    }

    @objc private func revealUserscript() {
        guard let url = userscriptURL() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                launchAtLoginItem.state = .off
            } else {
                try SMAppService.mainApp.register()
                launchAtLoginItem.state = .on
            }
        } catch {
            // Ignore if not running from a signed/installed .app bundle
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
