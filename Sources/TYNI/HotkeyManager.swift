import AppKit
import Carbon
import CoreGraphics
import Foundation

/// Registers browser-scoped macOS hotkeys using Carbon RegisterEventHotKey (no Accessibility permission required)
/// and tracks holding a single modifier key (Option or Control) to activate Liquid Glass click-to-zap mode.
@MainActor
final class HotkeyManager {
    enum HoldKey: String, Sendable {
        case option
        case control

        var flag: NSEvent.ModifierFlags {
            switch self {
            case .option: return .option
            case .control: return .control
            }
        }

        var symbol: String {
            switch self {
            case .option: return "⌥ Option"
            case .control: return "⌃ Control"
            }
        }
    }

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var workspaceObserver: NSObjectProtocol?
    private var pollTimer: DispatchSourceTimer?
    private var globalFlagsMonitor: Any?
    private var lastMouseLocation: NSPoint = .zero
    private var holdDebounceTask: Task<Void, Never>?
    private var isRegistered = false
    private(set) var isHoldActive = false

    var holdKey: HoldKey = .option {
        didSet {
            if holdKey != oldValue {
                endHoldIfNeeded()
            }
        }
    }

    var onHotkey: ((BridgeAction) -> Void)?
    var onActiveStateChanged: ((Bool) -> Void)?
    var onHoldStateChanged: ((Bool) -> Void)?
    var onPointerMovedWhileHeld: (() -> Void)?

    var isPaused: Bool = false {
        didSet {
            if isPaused != oldValue {
                refreshRegistration()
            }
        }
    }

    static let supportedBrowserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.brave.Browser",
        "com.google.Chrome",
        "company.thebrowser.Browser", // Arc
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "app.zen-browser.zen",
        "com.kagi.kagimacOS", // Orion
        "com.operasoftware.Opera"
    ]

    private static let signature: OSType = 0x52475954 // 'RGYT'

    func start() {
        if workspaceObserver == nil {
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let bundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor [weak self] in
                    self?.refreshRegistration(frontmostBundleID: bundleID)
                }
            }
        }
        refreshRegistration()
    }

    func stop() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        unregisterAll()
    }

    func refreshRegistration(frontmostBundleID: String? = nil) {
        let bundleID = frontmostBundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let shouldBeActive = !isPaused && bundleID.map { Self.supportedBrowserBundleIDs.contains($0) } ?? false

        if shouldBeActive && !isRegistered {
            registerDefaults()
            installHoldMonitors()
        } else if !shouldBeActive && isRegistered {
            unregisterAll()
        }
        onActiveStateChanged?(isRegistered)
    }

    private func installHoldMonitors() {
        if globalFlagsMonitor == nil {
            globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluateCurrentModifiers()
                }
            }
        }
        guard pollTimer == nil else { return }
        lastMouseLocation = NSEvent.mouseLocation
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(35), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.evaluateCurrentModifiers()
                if self.isHoldActive {
                    let loc = NSEvent.mouseLocation
                    if loc != self.lastMouseLocation {
                        self.lastMouseLocation = loc
                        self.onPointerMovedWhileHeld?()
                    }
                }
            }
        }
        timer.resume()
        pollTimer = timer
    }

    private func evaluateCurrentModifiers() {
        guard isRegistered, !isPaused else { return }
        let cgFlags = CGEventSource.flagsState(.combinedSessionState)
        let hidFlags = CGEventSource.flagsState(.hidSystemState)
        let nsFlags = NSEvent.modifierFlags
        let carbonMods = GetCurrentKeyModifiers()
        let optDown = CGEventSource.keyState(.combinedSessionState, key: 58)
            || CGEventSource.keyState(.combinedSessionState, key: 61)
            || (carbonMods & UInt32(optionKey)) != 0
            || cgFlags.contains(.maskAlternate)
            || hidFlags.contains(.maskAlternate)
            || nsFlags.contains(.option)
        let ctrlDown = CGEventSource.keyState(.combinedSessionState, key: 59)
            || CGEventSource.keyState(.combinedSessionState, key: 62)
            || (carbonMods & UInt32(controlKey)) != 0
            || cgFlags.contains(.maskControl)
            || hidFlags.contains(.maskControl)
            || nsFlags.contains(.control)
        let otherDown = (carbonMods & UInt32(cmdKey | shiftKey)) != 0
            || !cgFlags.intersection([.maskCommand, .maskShift]).isEmpty
            || !hidFlags.intersection([.maskCommand, .maskShift]).isEmpty
            || !nsFlags.intersection([.command, .shift]).isEmpty
        handleHoldPoll(
            optDown: optDown,
            ctrlDown: ctrlDown,
            otherModifiers: otherDown
        )
    }

    private func removeHoldMonitors() {
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
        pollTimer?.cancel()
        pollTimer = nil
        endHoldIfNeeded()
    }

    private func handleHoldPoll(optDown: Bool, ctrlDown: Bool, otherModifiers: Bool) {
        let onlyTargetKey: Bool
        switch holdKey {
        case .option:
            onlyTargetKey = optDown && !ctrlDown && !otherModifiers
        case .control:
            onlyTargetKey = ctrlDown && !optDown && !otherModifiers
        }

        if onlyTargetKey {
            guard !isHoldActive, holdDebounceTask == nil else { return }
            holdDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard !Task.isCancelled, let self else { return }
                self.holdDebounceTask = nil
                guard self.isRegistered, !self.isPaused else { return }
                self.isHoldActive = true
                self.onHoldStateChanged?(true)
            }
        } else {
            endHoldIfNeeded()
        }
    }

    private func endHoldIfNeeded() {
        holdDebounceTask?.cancel()
        holdDebounceTask = nil
        if isHoldActive {
            isHoldActive = false
            onHoldStateChanged?(false)
        }
    }

    private func registerDefaults() {
        unregisterAll()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }

                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let action: BridgeAction? = switch hotKeyID.id {
                case 1: .notInterested
                case 2: .dontRecommendChannel
                case 3: .undo
                default: nil
                }
                if let action {
                    Task { @MainActor in
                        manager.onHotkey?(action)
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else { return }

        let modifiers = UInt32(controlKey | optionKey)
        // Control + Option + X -> Not interested
        register(keyCode: UInt32(kVK_ANSI_X), modifiers: modifiers, id: 1)
        // Control + Option + D -> Don't recommend channel
        register(keyCode: UInt32(kVK_ANSI_D), modifiers: modifiers, id: 2)
        // Control + Option + Z -> Undo
        register(keyCode: UInt32(kVK_ANSI_Z), modifiers: modifiers, id: 3)
        isRegistered = true
    }

    func unregisterAll() {
        removeHoldMonitors()
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        isRegistered = false
    }

    private func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        }
    }
}
