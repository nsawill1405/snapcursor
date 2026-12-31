import AppKit
import SnapCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var engine: EngineController?
    private var controlServer: ControlServer?
    private var onboardingWindow: NSWindow?
    private var permissionTimer: Timer?
    private var didRequestSystemPrompt = false

    private var strength: Strength = .balanced
    private var enabledSetting = true
    private var freeAimSetting = false
    private var showHintsSetting = false
    private var menuOpen = false
    private var menuDirty = false

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.reset()
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "strength"), let stored = Strength(rawValue: raw) {
            strength = stored
        }
        if defaults.object(forKey: "enabled") != nil {
            enabledSetting = defaults.bool(forKey: "enabled")
        }
        if defaults.object(forKey: "showHints") != nil {
            showHintsSetting = defaults.bool(forKey: "showHints")
        }
        if defaults.object(forKey: "freeAim") != nil {
            freeAimSetting = defaults.bool(forKey: "freeAim")
        }
        if CommandLine.arguments.contains("--paused") {
            enabledSetting = false
        }

        setupStatusItem()
        startControlServer()
        if Permissions.accessibilityTrusted {
            startEngine()
        } else {
            Log.info("Accessibility not trusted at launch; showing onboarding")
            showOnboarding()
            startPermissionPolling()
        }
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        permissionTimer = nil
        controlServer?.stop()
        controlServer = nil
        engine?.stop()
    }

    // MARK: - Local control / MCP

    private func startControlServer() {
        let server = ControlServer { [weak self] request in
            guard let self else {
                return ControlResponse(ok: false, error: "SnapCursor is shutting down")
            }
            return self.handleControl(request)
        }
        do {
            try server.start()
            controlServer = server
            Log.info("Control socket ready at \(SnapControlEndpoint.socketPath)")
        } catch {
            Log.warn("Control server failed: \(error.localizedDescription)")
        }
    }

    private func currentStatus() -> SnapStatus {
        guard let engine else {
            return SnapStatus(
                engineReady: false,
                enabled: false,
                freeAim: false,
                visuals: false,
                tapStatus: "not started",
                strength: strength.rawValue,
                targetCount: 0,
                scanApp: nil,
                scanTruncated: false
            )
        }
        let outcome = engine.lastScanOutcome
        return SnapStatus(
            engineReady: true,
            enabled: engine.enabled,
            freeAim: engine.freeAim,
            visuals: engine.showHints,
            tapStatus: engine.tapStatus,
            strength: strength.rawValue,
            targetCount: outcome?.targets.count ?? 0,
            scanApp: outcome?.appName,
            scanTruncated: (outcome?.truncated ?? false) && !(outcome?.refreshing ?? false)
        )
    }

    private func handleControl(_ request: ControlRequest) -> ControlResponse {
        switch request.command {
        case .status:
            return ControlResponse(ok: true, status: currentStatus())
        case .setEnabled:
            guard let engine else {
                return ControlResponse(
                    ok: false,
                    status: currentStatus(),
                    error: "SnapCursor engine is not running; grant Accessibility permission first"
                )
            }
            guard let value = request.value else {
                return ControlResponse(
                    ok: false,
                    status: currentStatus(),
                    error: "value (boolean) is required for set_enabled"
                )
            }
            engine.setEnabled(value)
            return ControlResponse(ok: true, status: currentStatus())
        case .setVisuals:
            guard let engine else {
                return ControlResponse(
                    ok: false,
                    status: currentStatus(),
                    error: "SnapCursor engine is not running; grant Accessibility permission first"
                )
            }
            guard let value = request.value else {
                return ControlResponse(
                    ok: false,
                    status: currentStatus(),
                    error: "value (boolean) is required for set_visuals"
                )
            }
            engine.setShowHints(value)
            return ControlResponse(ok: true, status: currentStatus())
        }
    }

    // MARK: - Status bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "cursorarrow.motionlines", accessibilityDescription: "SnapCursor")
            ?? NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: "SnapCursor")
            ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "SnapCursor")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "SnapCursor"
        statusItem = item
    }

    private func rebuildMenu() {
        // Replacing the menu while it is open can close it under the user,
        // so defer refreshes (e.g. a scan finishing) until it closes.
        if menuOpen {
            menuDirty = true
            return
        }
        let menu = NSMenu()
        menu.delegate = self
        let trusted = Permissions.accessibilityTrusted

        let statusText: String
        if !trusted {
            statusText = "Accessibility needed"
        } else if let engine {
            if engine.tapStatus == "active" {
                if !engine.enabled {
                    statusText = "Paused"
                } else if engine.freeAim {
                    statusText = "Active · Free aim"
                } else {
                    statusText = "Active"
                }
            } else {
                statusText = "Event tap unavailable"
            }
        } else {
            statusText = "Starting…"
        }
        let header = NSMenuItem(title: "SnapCursor · \(statusText)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if trusted, let outcome = engine?.lastScanOutcome, enabledSetting {
            let detail: String
            if let error = outcome.error {
                detail = "Scan error: \(error)"
            } else {
                detail = "Sees \(outcome.targets.count) targets in \(outcome.appName ?? "?")"
            }
            let info = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        }
        menu.addItem(.separator())

        let enableItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        enableItem.target = self
        enableItem.state = enabledSetting ? .on : .off
        enableItem.isEnabled = engine != nil
        menu.addItem(enableItem)

        let hintsItem = NSMenuItem(title: "Show target hints (⌥L)", action: #selector(toggleHints), keyEquivalent: "")
        hintsItem.target = self
        hintsItem.state = (engine?.showHints ?? showHintsSetting) ? .on : .off
        hintsItem.isEnabled = engine != nil
        menu.addItem(hintsItem)

        let freeAimItem = NSMenuItem(title: "Free aim (tap ⌥)", action: #selector(toggleFreeAim), keyEquivalent: "")
        freeAimItem.target = self
        freeAimItem.state = (engine?.freeAim ?? freeAimSetting) ? .on : .off
        freeAimItem.isEnabled = engine != nil
        menu.addItem(freeAimItem)

        let strengthRoot = NSMenuItem(title: "Assist strength", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for option in Strength.allCases {
            let item = NSMenuItem(title: option.displayName, action: #selector(selectStrength(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = option == strength ? .on : .off
            submenu.addItem(item)
        }
        strengthRoot.submenu = submenu
        menu.addItem(strengthRoot)
        menu.addItem(.separator())

        if !trusted {
            let grant = NSMenuItem(title: "Grant Accessibility…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
            grant.target = self
            menu.addItem(grant)
        } else if engine == nil || engine?.tapStatus != "active" {
            let retry = NSMenuItem(title: "Restart SnapCursor engine", action: #selector(retryEngineTap), keyEquivalent: "")
            retry.target = self
            menu.addItem(retry)
            let settings = NSMenuItem(title: "Open Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
            settings.target = self
            menu.addItem(settings)
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit SnapCursor", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        let isRunning = trusted && engine != nil && engine?.tapStatus == "active"
        statusItem.button?.appearsDisabled = !(isRunning && enabledSetting)
    }

    // MARK: - Engine

    private func startEngine() {
        guard engine == nil else { return }
        let controller = EngineController(strength: strength)
        controller.onStateChange = { [weak self] in
            guard let self, let engine = self.engine else { return }
            if self.enabledSetting != engine.enabled {
                self.enabledSetting = engine.enabled
                UserDefaults.standard.set(engine.enabled, forKey: "enabled")
            }
            if self.freeAimSetting != engine.freeAim {
                self.freeAimSetting = engine.freeAim
                UserDefaults.standard.set(engine.freeAim, forKey: "freeAim")
            }
            if self.showHintsSetting != engine.showHints {
                self.showHintsSetting = engine.showHints
                UserDefaults.standard.set(engine.showHints, forKey: "showHints")
            }
            self.rebuildMenu()
        }
        engine = controller
        controller.setShowHints(showHintsSetting)
        controller.setFreeAim(freeAimSetting)
        let ok = controller.start()
        if !enabledSetting {
            controller.setEnabled(false)
        }
        Log.info("Engine start ok=\(ok) enabled=\(enabledSetting) strength=\(strength.rawValue)")
        rebuildMenu()
    }

    // MARK: - Permissions / onboarding

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.pollPermission()
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func pollPermission() {
        guard Permissions.accessibilityTrusted else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil
        Log.info("Accessibility permission granted")
        onboardingWindow?.close()
        onboardingWindow = nil
        if engine == nil {
            startEngine()
        }
        rebuildMenu()
    }

    private func showOnboarding() {
        if let window = onboardingWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 330),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "SnapCursor"
        window.isReleasedWhenClosed = false
        window.center()

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 330))
        window.contentView = content

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        icon.contentTintColor = .controlAccentColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .vertical)

        let title = makeLabel(
            "Give SnapCursor Accessibility access",
            font: .systemFont(ofSize: 20, weight: .semibold),
            color: .labelColor
        )
        let body = makeLabel(
            "SnapCursor reads the buttons near your pointer, draws hints over them and gently steers the cursor toward them. Those need Accessibility access.\n\nOpen System Settings → Privacy & Security → Accessibility and switch SnapCursor on, then come back here. If it is already listed after a rebuild, switch it off and on again.",
            font: .systemFont(ofSize: 13),
            color: .secondaryLabelColor
        )
        body.preferredMaxLayoutWidth = 444

        let openButton = NSButton(title: "Open System Settings", target: self, action: #selector(openAccessibilitySettings))
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"
        let checkButton = NSButton(title: "Check Again", target: self, action: #selector(checkPermissionNow))
        checkButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [openButton, checkButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10

        let stack = NSStackView(views: [icon, title, body, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])

        onboardingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if !didRequestSystemPrompt {
            didRequestSystemPrompt = true
            Permissions.requestAccessibilityPrompt()
        }
    }

    private func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = color
        label.isSelectable = false
        label.isEditable = false
        label.drawsBackground = false
        label.isBordered = false
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    // MARK: - Actions

    @objc private func toggleEnabled() {
        guard let engine else { return }
        engine.setEnabled(!engine.enabled)
    }

    @objc private func toggleHints() {
        let value = !(engine?.showHints ?? showHintsSetting)
        showHintsSetting = value
        UserDefaults.standard.set(value, forKey: "showHints")
        engine?.setShowHints(value)
        rebuildMenu()
    }

    @objc private func toggleFreeAim() {
        let value = !(engine?.freeAim ?? freeAimSetting)
        freeAimSetting = value
        UserDefaults.standard.set(value, forKey: "freeAim")
        engine?.setFreeAim(value)
        rebuildMenu()
    }

    @objc private func selectStrength(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let selected = Strength(rawValue: raw) else { return }
        strength = selected
        UserDefaults.standard.set(raw, forKey: "strength")
        engine?.setStrength(selected)
        rebuildMenu()
    }

    @objc private func openAccessibilitySettings() {
        Permissions.openAccessibilitySettings()
        if !Permissions.accessibilityTrusted {
            // showOnboarding reopens and re-activates an existing window too.
            showOnboarding()
            startPermissionPolling()
        }
    }

    @objc private func checkPermissionNow() {
        pollPermission()
        if !Permissions.accessibilityTrusted {
            NSSound.beep()
        }
    }

    @objc private func retryEngineTap() {
        engine?.stop()
        engine = nil
        if Permissions.accessibilityTrusted {
            startEngine()
        }
        rebuildMenu()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        if menu === statusItem.menu {
            menuOpen = true
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menuOpen = false
        if menuDirty {
            menuDirty = false
            rebuildMenu()
        }
    }
}
