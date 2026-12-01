import AppKit

/// Lightweight, non-activating Liquid Glass floating pill positioned near the mouse cursor.
@MainActor
final class MicroHUD {
    private var panel: NSPanel?
    private var containerView: NSView?
    private var iconLabel: NSTextField?
    private var textLabel: NSTextField?
    private var hideTask: Task<Void, Never>?
    private var isPersistent = false
    private var displayGeneration: UInt64 = 0

    func show(_ message: String, emoji: String = "😡", duration: TimeInterval = 0.85) {
        isPersistent = false
        hideTask?.cancel()
        render(message: message, emoji: emoji)

        hideTask = Task { @MainActor [weak self] in
            let ns = UInt64(max(0.15, duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self, !self.isPersistent else { return }
            self.fadeOut()
        }
    }

    func showPersistent(_ message: String, emoji: String = "😡") {
        hideTask?.cancel()
        isPersistent = true
        render(message: message, emoji: emoji)
    }

    func hide() {
        hideTask?.cancel()
        isPersistent = false
        fadeOut()
    }

    func updatePositionNearMouse() {
        guard let panel, panel.isVisible else { return }
        position(panel: panel)
    }

    private func render(message: String, emoji: String) {
        displayGeneration &+= 1
        ensurePanel()
        guard let panel, let iconLabel, let textLabel, let containerView else { return }

        iconLabel.stringValue = emoji
        textLabel.stringValue = message
        textLabel.sizeToFit()
        iconLabel.sizeToFit()

        let paddingX: CGFloat = 14
        let paddingY: CGFloat = 8
        let gap: CGFloat = 7
        let width = ceil(paddingX * 2 + iconLabel.frame.width + gap + textLabel.frame.width)
        let height = ceil(max(iconLabel.frame.height, textLabel.frame.height) + paddingY * 2)

        panel.setContentSize(NSSize(width: width, height: height))
        containerView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        if let superview = textLabel.superview, superview !== containerView {
            superview.frame = containerView.bounds
        }
        iconLabel.frame.origin = NSPoint(x: paddingX, y: (height - iconLabel.frame.height) / 2)
        textLabel.frame.origin = NSPoint(x: paddingX + iconLabel.frame.width + gap, y: (height - textLabel.frame.height) / 2)

        position(panel: panel)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    private func fadeOut() {
        guard let panel, panel.isVisible else { return }
        displayGeneration &+= 1
        let expectedGen = displayGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isPersistent, self.displayGeneration == expectedGen else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    private func ensurePanel() {
        guard panel == nil else { return }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false

        let hostView: NSView
        let contentContainer: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 16
            glass.tintColor = NSColor.systemRed.withAlphaComponent(0.14)
            let inner = NSView()
            inner.autoresizingMask = [.width, .height]
            glass.contentView = inner
            hostView = glass
            contentContainer = inner
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 14
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.5
            effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
            hostView = effect
            contentContainer = effect
        }

        let icon = NSTextField(labelWithString: "😡")
        icon.font = .systemFont(ofSize: 15)

        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .labelColor

        contentContainer.addSubview(icon)
        contentContainer.addSubview(label)
        p.contentView = hostView

        self.panel = p
        self.containerView = hostView
        self.iconLabel = icon
        self.textLabel = label
    }

    private func position(panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let size = panel.frame.size
        var origin = NSPoint(x: mouse.x + 18, y: mouse.y - size.height - 16)

        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            origin.x = min(max(origin.x, vf.minX + 8), vf.maxX - size.width - 8)
            origin.y = min(max(origin.y, vf.minY + 8), vf.maxY - size.height - 8)
        }

        panel.setFrameOrigin(origin)
    }
}
