//  Copyright © Takuto Nakamura, AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Cocoa
import ServiceManagement

@MainActor
final class SpinnerAnimator {
    var onFrame: ((NSImage) -> Void)?
    
    private let preferences = Preferences.shared
    private var style = SpinnerCatalog.fallback
    private var frames: [NSImage] = []
    private var timer: Timer?
    private var currentFrame = 0
    private var currentInterval: Double = -1
    private static let minimumInterval = 1.0 / 24.0
    private static let speedTolerance = 0.15
    private var lastFrameDate = Date.distantPast
    private(set) var skyState: SkyIcon.State?

    func load(style: SpinnerStyle, effect: SpinnerEffect) {
        self.style = style
        let supportedEffect = style.supportedEffect(effect)
        let height = NSStatusBar.system.thickness - 2

        if style.isDrawn {
            let state = SkyWeatherService.shared.sky
            skyState = state
            frames = SkyIcon.frames(state, height: height, effect: supportedEffect)
        } else {
            skyState = nil
            frames = loadFrames(style: style, effect: supportedEffect, height: height)
        }

        currentFrame = 0
        currentInterval = -1
        if let first = frames.first {
            onFrame?(first)
        }
    }

    private func loadFrames(style: SpinnerStyle, effect: SpinnerEffect, height: CGFloat) -> [NSImage] {
        (0 ..< style.frameCount).compactMap { index in
            guard var image = NSImage(named: style.frameName(at: index))?.copy() as? NSImage else { return nil }

            image.size = NSSize(width: height / image.size.height * image.size.width, height: height)

            if style.supportsEffect {
                switch effect {
                case .original:
                    image.isTemplate = false
                case .whiteShaded:
                    image.isTemplate = true
                    image = image.imageWithTint(color: NSColor(red: 1, green: 1, blue: 1, alpha: 0.8))
                case .blackShaded:
                    image.isTemplate = true
                    image = image.imageWithTint(color: NSColor(red: 0, green: 0, blue: 0, alpha: 0.8))
                case .automatic:
                    image.isTemplate = true
                }
            }
            return image
        }
    }

    func updateSpeed(usage: Double) {
        guard frames.count > 1 else {
            stop()
            return
        }

        let load = max(1.0, min(100.0, usage / Double(frames.count)))
        let interval = max(Self.minimumInterval, 0.25 / load * Double(style.speedCoefficient))

        guard currentInterval <= 0 || abs(interval - currentInterval) > currentInterval * Self.speedTolerance else {
            return
        }

        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }

        timer.fireDate = max(lastFrameDate.addingTimeInterval(interval), Date())

        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        currentInterval = interval
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        currentInterval = -1
    }

    private func advance() {
        if frames.isEmpty || frames.count == 1 { return }

        lastFrameDate = Date()
        currentFrame += preferences.invertsRotation ? -1 : 1
        if currentFrame >= frames.count {
            currentFrame = 0
        } else if currentFrame < 0 {
            currentFrame = frames.count - 1
        }

        onFrame?(frames[currentFrame])
    }
}

extension NSImage {
    func imageWithTint(color: NSColor) -> NSImage {
        guard let tintedImage = self.copy() as? NSImage else { return self }
        tintedImage.lockFocus()

        color.set()
        NSRect(origin: .zero, size: tintedImage.size).fill(using: .sourceAtop)

        tintedImage.unlockFocus()
        return tintedImage
    }
}

@MainActor
protocol AppMenuControllerDelegate: AnyObject {
    func appMenuDidChangeSpinnerAppearance(_ controller: AppMenuController)
    func appMenuDidRequestDisplayRefresh(_ controller: AppMenuController)
    func appMenuDidRequestQuit(_ controller: AppMenuController)
}

enum LoginItemService {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

private enum CustomSpotlightFeature: Int, CaseIterable {
    case applications
    case commands
    case calculator
    case converters
    case time
    case weather
    case webSearch
    case files
    case contacts
    case calendar
    case notes
    case mail
    case actions

    var title: String {
        switch self {
        case .applications: localizedString("Applications")
        case .commands: localizedString("Terminal commands")
        case .calculator: localizedString("Calculator")
        case .converters: localizedString("Converters")
        case .time: localizedString("Time and dates")
        case .weather: localizedString("Weather")
        case .webSearch: localizedString("Web search")
        case .files: localizedString("Files")
        case .contacts: localizedString("Contacts")
        case .calendar: localizedString("Calendar and Reminders")
        case .notes: localizedString("Notes")
        case .mail: localizedString("Mail")
        case .actions: localizedString("Actions")
        }
    }

    var keyPath: ReferenceWritableKeyPath<Preferences, Bool> {
        switch self {
        case .applications: \.spotlightApplicationsEnabled
        case .commands: \.spotlightCommandsEnabled
        case .calculator: \.spotlightCalculatorEnabled
        case .converters: \.spotlightConvertersEnabled
        case .time: \.spotlightTimeEnabled
        case .weather: \.spotlightWeatherEnabled
        case .webSearch: \.spotlightWebSearchEnabled
        case .files: \.spotlightFilesEnabled
        case .contacts: \.spotlightContactsEnabled
        case .calendar: \.spotlightCalendarEnabled
        case .notes: \.spotlightNotesEnabled
        case .mail: \.spotlightMailEnabled
        case .actions: \.spotlightActionsEnabled
        }
    }

    var permissions: [SpotlightPermission] {
        switch self {
        case .commands: [.terminal]
        case .weather: [.weather]
        case .files: [.files]
        case .contacts: [.contacts]
        case .calendar: [.events, .reminders]
        case .notes: [.notes]
        case .mail: [.mail]
        case .actions: [.events, .reminders, .notes, .notifications]
        case .applications, .calculator, .converters, .time, .webSearch: []
        }
    }
}

@MainActor
final class AppMenuController: NSObject {
    weak var delegate: AppMenuControllerDelegate?

    private let permissionRequester: ([SpotlightPermission]) -> Void

    init(
        permissionRequester: @escaping ([SpotlightPermission]) -> Void = { SpotlightPermissions.request($0) }
    ) {
        self.permissionRequester = permissionRequester
        super.init()
    }

    private(set) var menu = NSMenu()
    private let preferences = Preferences.shared

    private var displaysItem: NSMenuItem?
    private var effectsItem: NSMenuItem?
    private var effectItems: [NSMenuItem] = []
    private var rotationItem: NSMenuItem?
    private var backlightItem: NSMenuItem?
    private var spotlightItem: NSMenuItem?
    private var spotlightSubmenuItems: [NSMenuItem] = []
    private var spotlightHotkeyItems: [NSMenuItem] = []
    private var autostartItem: NSMenuItem?

    func rebuild() {
        let menu = NSMenu()

        menu.addItem(item(localizedString("Activity Monitor"),
                          symbol: "ellipsis.curlybraces",
                          action: #selector(openActivityMonitor)))

        menu.addItem(item(localizedString("Show load in menu"),
                          symbol: "cpu",
                          action: #selector(toggleStatusText),
                          state: preferences.showsCPUInMenuBar))

        let autostart = item(localizedString("Enable Autostart"),
                             symbol: "character",
                             action: #selector(toggleLaunchAtLogin),
                             state: LoginItemService.isEnabled)
        menu.addItem(autostart)
        autostartItem = autostart

        menu.addItem(.separator())

        let displays = item(localizedString("HDMI/DVI DDC enabled"),
                            symbol: "display.2",
                            action: #selector(refreshDisplays))
        displays.submenu = NSMenu()
        menu.addItem(displays)
        displaysItem = displays

        menu.addItem(item(localizedString("Always use custom OSD"),
                          symbol: "dot.scope.display",
                          action: #selector(toggleCustomOSD),
                          state: preferences.alwaysUsesCustomOSD))

        menu.addItem(.separator())

        let spotlight = item(localizedString("Spotlight Panel"),
                             symbol: "magnifyingglass",
                             action: #selector(toggleCustomSpotlight),
                             state: preferences.usesCustomSpotlight)
        spotlight.submenu = customSpotlightSubmenu()
        menu.addItem(spotlight)
        spotlightItem = spotlight

        let backlight = item(localizedString("Keyboard backlight on F5/F6"),
                             symbol: "keyboard",
                             action: #selector(toggleKeyboardBacklightKeys),
                             state: preferences.usesKeyboardBacklightKeys)
        menu.addItem(backlight)
        backlightItem = backlight

        menu.addItem(item(localizedString("Use system language"),
                          symbol: "translate",
                          action: #selector(toggleLocalization),
                          state: preferences.usesSystemLanguage))

        menu.addItem(item(localizedString("Show external ip address"),
                          symbol: "globe",
                          action: #selector(toggleExternalAddress),
                          state: preferences.showsExternalAddress))

        menu.addItem(.separator())

        let spinners = item(localizedString("Spinners"), symbol: "checklist.unchecked", action: nil)
        spinners.submenu = spinnersSubmenu()
        menu.addItem(spinners)

        let effects = item(localizedString("Effects"), symbol: "wand.and.sparkles.inverse", action: nil)
        let effectsSubmenu = submenu(SpinnerEffect.allCases.map {
            ($0.title, $0.rawValue == preferences.spinnerEffect)
        }, action: #selector(changeEffect(sender:)))
        effectItems = effectsSubmenu.items

        let rotation = item(localizedString("Invert rotation"),
                            symbol: "",
                            action: #selector(toggleRotation),
                            state: preferences.invertsRotation)
        effectsSubmenu.addItem(.separator())
        effectsSubmenu.addItem(rotation)
        effects.submenu = effectsSubmenu
        menu.addItem(effects)
        effectsItem = effects
        rotationItem = rotation

        menu.addItem(.separator())

        menu.addItem(item(localizedString("About"), symbol: "info", action: #selector(showAbout)))
        menu.addItem(item(localizedString("Quit"), symbol: "xmark", action: #selector(quit)))

        self.menu = menu
                
        refreshSpinnerState()
        refreshDeviceItems()
    }

    func updateDisplays(_ displays: [Display]) {
        let submenu = NSMenu()

        for display in displays {
            let entry = item(display.name,
                            symbol: "display",
                            action: display.isBuiltIn() ? nil : #selector(refreshDisplays))
            submenu.addItem(entry)
        }

        displaysItem?.submenu = submenu
    }

    func refreshSpinnerState() {
        let style = SpinnerCatalog.style(validating: preferences.spinnerName)
        let selectedEffect = SpinnerEffect(rawValue: preferences.spinnerEffect) ?? .original
        let supportedEffect = style.supportedEffect(selectedEffect)
        if preferences.spinnerEffect != supportedEffect.rawValue {
            preferences.spinnerEffect = supportedEffect.rawValue
        }

        effectsItem?.isEnabled = style.supportsEffect
        for (item, effect) in zip(effectItems, SpinnerEffect.allCases) {
            item.isEnabled = style.supportsEffect
            item.state = effect == supportedEffect ? .on : .off
        }
        rotationItem?.isEnabled = style.frameCount > 1
    }

    private func accentSymbol(_ name: String, describedBy description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        guard let tint = AccentPalette.iconTint else { return image }
        return image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint]))
    }
    
    private func item(_ title: String, symbol: String, action: Selector?, state: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        
        if !symbol.isEmpty {
            item.image = accentSymbol(symbol, describedBy: title)
        }
        
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .visible
        }
        
        item.state = state ? .on : .off
        return item
    }

    private func submenu(_ entries: [(title: String, selected: Bool)], action: Selector) -> NSMenu {
        let submenu = NSMenu()
        for entry in entries {
            let item = NSMenuItem(title: entry.title, action: action, keyEquivalent: "")
            item.target = self
            item.state = entry.selected ? .on : .off
            submenu.addItem(item)
        }
        return submenu
    }

    private func spinnersSubmenu() -> NSMenu {
        let submenu = NSMenu()
        for style in SpinnerCatalog.all {
            let item = NSMenuItem(title: style.name, action: #selector(changeSpinner(sender:)), keyEquivalent: "")
            item.target = self
            item.state = style.name == preferences.spinnerName ? .on : .off
            if let image = previewImage(for: style) {
                item.image = image
                if #available(macOS 27.0, *) {
                    item.preferredImageVisibility = .visible
                }
                
            }
            submenu.addItem(item)
        }
        return submenu
    }

    private func customSpotlightSubmenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        var managedItems: [NSMenuItem] = []

        for feature in CustomSpotlightFeature.allCases {
            let featureItem = item(feature.title,
                                   symbol: "",
                                   action: #selector(toggleCustomSpotlightFeature),
                                   state: preferences[keyPath: feature.keyPath])
            featureItem.tag = feature.rawValue
            submenu.addItem(featureItem)
            managedItems.append(featureItem)
        }

        submenu.addItem(.separator())
        var hotkeyItems: [NSMenuItem] = []
        for choice in SpotlightHotkeyChoice.allCases {
            let hotkeyItem = item(choice.title,
                                  symbol: "",
                                  action: #selector(selectCustomSpotlightHotkey),
                                  state: KeyboardController.shared.activeSpotlightHotkeyChoice == choice)
            hotkeyItem.tag = choice == .control ? 0 : 1
            submenu.addItem(hotkeyItem)
            managedItems.append(hotkeyItem)
            hotkeyItems.append(hotkeyItem)
        }
        spotlightSubmenuItems = managedItems
        spotlightHotkeyItems = hotkeyItems
        refreshCustomSpotlightItems()
        return submenu
    }

    private func refreshCustomSpotlightItems() {
        let enabled = preferences.usesCustomSpotlight
        spotlightItem?.state = enabled ? .on : .off
        spotlightSubmenuItems.forEach { $0.isEnabled = enabled }
        for feature in CustomSpotlightFeature.allCases {
            spotlightSubmenuItems.first { $0.tag == feature.rawValue && $0.action == #selector(toggleCustomSpotlightFeature) }?.state =
                preferences[keyPath: feature.keyPath] ? .on : .off
        }
        for item in spotlightHotkeyItems {
            let choice: SpotlightHotkeyChoice = item.tag == 0 ? .control : .command
            item.state = KeyboardController.shared.activeSpotlightHotkeyChoice == choice ? .on : .off
        }
    }

    private func previewImage(for style: SpinnerStyle) -> NSImage? {
        let height: CGFloat = 19
        if style.isDrawn {
            return SkyIcon.frames(SkyWeatherService.shared.sky, height: height, effect: .original).first
        }

        let imageName = (style.frameCount == 1) ? (style.name) : (style.name + " 1")
        guard let image = NSImage(named: imageName)?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: height / image.size.height * image.size.width, height: height)
        return image
    }

    private func selectExclusively(_ sender: NSMenuItem) {
        sender.menu?.items.filter { $0.action == sender.action }.forEach { $0.state = .off }
        sender.state = .on
    }

    @objc private func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app", isDirectory: true)
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func toggleStatusText(sender: NSMenuItem) {
        preferences.showsCPUInMenuBar.toggle()
        sender.state = preferences.showsCPUInMenuBar ? .on : .off
    }

    @objc private func toggleLaunchAtLogin(sender: NSMenuItem) {
        do {
            try LoginItemService.setEnabled(!LoginItemService.isEnabled)
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }

        sender.state = LoginItemService.isEnabled ? .on : .off
        if LoginItemService.requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func toggleCustomOSD(sender: NSMenuItem) {
        preferences.alwaysUsesCustomOSD.toggle()
        sender.state = preferences.alwaysUsesCustomOSD ? .on : .off
        delegate?.appMenuDidRequestDisplayRefresh(self)
    }

    @objc private func toggleCustomSpotlight(sender: NSMenuItem) {
        preferences.usesCustomSpotlight.toggle()
        if preferences.usesCustomSpotlight {
            SpotlightPanelController.shared.start()
            KeyboardController.shared.startSpotlightHotkey()
            permissionRequester(SpotlightPermissions.enabledPermissions())
        } else {
            KeyboardController.shared.stopSpotlightHotkey()
            SpotlightPanelController.shared.stop()
        }
        refreshCustomSpotlightItems()
    }

    @objc private func toggleCustomSpotlightFeature(sender: NSMenuItem) {
        guard let feature = CustomSpotlightFeature(rawValue: sender.tag) else { return }
        preferences[keyPath: feature.keyPath].toggle()
        sender.state = preferences[keyPath: feature.keyPath] ? .on : .off
        if preferences[keyPath: feature.keyPath] {
            permissionRequester(feature.permissions)
        }
        SpotlightPanelController.shared.viewModel.panelDidShow()
    }

    @objc private func selectCustomSpotlightHotkey(sender: NSMenuItem) {
        let choice: SpotlightHotkeyChoice = sender.tag == 0 ? .control : .command
        KeyboardController.shared.selectSpotlightHotkey(choice)
        refreshCustomSpotlightItems()
    }

    @objc private func toggleKeyboardBacklightKeys(sender: NSMenuItem) {
        preferences.usesKeyboardBacklightKeys.toggle()
        sender.state = preferences.usesKeyboardBacklightKeys ? .on : .off
        
        let backlight = KeyboardController.shared
        
        if preferences.usesKeyboardBacklightKeys {
            // Включаем функционал - сохраняем и отключаем автояркость
            let currentAutoState = backlight.isAutoBrightnessEnabled
            backlight.setSavedAutoBrightnessState(currentAutoState)
            
            if currentAutoState {
                backlight.setAutoBrightnessEnabled(false)
            }
        } else {
            // Выключаем функционал - восстанавливаем предыдущее состояние автояркости
            if let savedState = backlight.savedAutoBrightnessState {
                backlight.setAutoBrightnessEnabled(savedState)
                backlight.setSavedAutoBrightnessState(nil)
            }
        }
        KeyboardController.shared.update()
    }

    @objc private func toggleLocalization(sender: NSMenuItem) {
        preferences.usesSystemLanguage.toggle()
        rebuild()
        delegate?.appMenuDidRequestDisplayRefresh(self)
        delegate?.appMenuDidChangeSpinnerAppearance(self)
    }

    @objc private func toggleExternalAddress(sender: NSMenuItem) {
        preferences.showsExternalAddress.toggle()
        sender.state = preferences.showsExternalAddress ? .on : .off
    }

    func refreshDeviceItems() {
        KeyboardController.shared.retrySpotlightHotkey()
        refreshCustomSpotlightItems()
        backlightItem?.isHidden = !KeyboardController.shared.isAvailable
        autostartItem?.state = LoginItemService.isEnabled ? .on : .off
    }

    @objc private func toggleRotation(sender: NSMenuItem) {
        preferences.invertsRotation.toggle()
        sender.state = preferences.invertsRotation ? .on : .off
    }

    @objc private func changeSpinner(sender: NSMenuItem) {
        selectExclusively(sender)
        preferences.spinnerName = SpinnerCatalog.style(validating: sender.title).name
        if SpinnerCatalog.style(validating: preferences.spinnerName).isDrawn {
            permissionRequester([.weather])
        }
        refreshSpinnerState()
        delegate?.appMenuDidChangeSpinnerAppearance(self)
    }

    @objc private func changeEffect(sender: NSMenuItem) {
        selectExclusively(sender)
        if let effect = SpinnerEffect.allCases.first(where: { $0.title == sender.title }) {
            preferences.spinnerEffect = effect.rawValue
        }
        delegate?.appMenuDidChangeSpinnerAppearance(self)
    }

    @objc private func refreshDisplays() {
        delegate?.appMenuDidRequestDisplayRefresh(self)
    }

    @objc private func quit() {
        delegate?.appMenuDidRequestQuit(self)
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "System Spinner v\(UpdateChecker.shared.installedVersion)"
        alert.informativeText = localizedString("""
                                                System Spinner brings system monitoring, everyday Mac controls, and quick search to your menu bar.

                                                Minimal, fast, and light.

                                                Author: @Andrey.Lysikov
                                                """)
        alert.alertStyle = .informational
        alert.addButton(withTitle: localizedString("Goto site"))
        alert.addButton(withTitle: localizedString("Check new version"))
        alert.addButton(withTitle: localizedString("Close"))

        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(UpdateChecker.repositoryURL)
        case .alertSecondButtonReturn:
            UpdateChecker.shared.check(force: true)
        default:
            break
        }
    }
}

@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let animator = SpinnerAnimator()
    private let menuController = AppMenuController()
    private let metrics = MetricsService.shared
    private let preferences = Preferences.shared
    private let usageController = UsageViewController.freshController()
    private var metricsObserver: UUID?
    private var lastUsage: Double = 0
    private var clickMonitors: [Any] = []
    private var skyTimer: Timer?
    private let weather = SkyWeatherService.shared
    private static let skyRefreshInterval: TimeInterval = 60

    func start() {
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        }

        popover.contentViewController = usageController
        popover.behavior = .transient

        animator.onFrame = { [weak self] image in
            self?.statusItem.button?.image = image
        }

        menuController.delegate = self
        menuController.rebuild()

        DisplayManager.shared.onDisplaysChanged = { [weak self] displays in
            self?.menuController.updateDisplays(displays)
        }
        DisplayManager.shared.start()

        observeWorkspace()

        weather.onChange = { [weak self] in self?.refreshSky() }
        resume()
    }

    func stop() {
        pause()
        stopClickMonitoring()
        weather.cancel()
    }

    private func startSkyTimer() {
        guard skyTimer == nil else { return }
        let timer = Timer(timeInterval: Self.skyRefreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSky() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        skyTimer = timer
    }

    private func stopSkyTimer() {
        skyTimer?.invalidate()
        skyTimer = nil
    }

    private func refreshSky() {
        guard let shown = animator.skyState else { return }
        weather.refreshIfNeeded()
        if weather.sky != shown {
            reloadSpinner()
        }
    }

    @objc private func resume() {
        reloadSpinner()

        var newToken: UUID?
        if metricsObserver == nil {
            let token = UUID()
            metricsObserver = token
            newToken = token
        }

        Task { [weak self] in
            guard let self else { return }

            if let newToken {
                await metrics.addObserver(newToken) { [weak self] snapshot in
                    self?.apply(snapshot)
                }
            }
            await metrics.start(interval: 1.0)
        }

        DisplayManager.shared.setNeedsRefresh()
    }

    @objc private func pause() {
        closePopover()
        animator.stop()
        stopSkyTimer()
        Task { await metrics.stop() }
    }

    private func apply(_ snapshot: MetricsSnapshot) {
        lastUsage = max(snapshot.cpuUsage, snapshot.gpuUsage)

        if preferences.showsCPUInMenuBar {
            statusItem.button?.title = String(format: "%2d%%", Int(lastUsage))
        } else if statusItem.button?.title != "" {
            statusItem.button?.title = ""
        }

        animator.updateSpeed(usage: lastUsage)
    }

    private func reloadSpinner() {
        let style = SpinnerCatalog.style(validating: preferences.spinnerName)
        let effect = SpinnerEffect(rawValue: preferences.spinnerEffect) ?? .original
        animator.load(style: style, effect: effect)
        animator.updateSpeed(usage: lastUsage)

        if style.isDrawn {
            weather.refreshIfNeeded()
            startSkyTimer()
        } else {
            weather.cancel()
            stopSkyTimer()
        }
    }

    @objc private func handleClick() {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .leftMouseUp {
            if popover.isShown {
                closePopover()
            } else {
                showPopover()
            }
        } else {
            let menu = menuController.menu
            menu.delegate = self
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        button.window?.layoutIfNeeded()

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard let window = popover.contentViewController?.view.window else { return }
        var behavior = window.collectionBehavior
        behavior.remove(.moveToActiveSpace) // несовместим с canJoinAllSpaces
        behavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
        window.collectionBehavior = behavior
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self, weak window] in
            guard self?.popover.isShown == true else { return }
            window?.makeKey()
        }

        startClickMonitoring()
    }

    @objc func closePopover() {
        usageController.closeDetail()
        if popover.isShown {
            popover.performClose(nil)
        }
        stopClickMonitoring()
    }

    private func startClickMonitoring() {
        guard clickMonitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]

        let local = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.dismiss(for: event)
            return event
        }

        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePopover() }
        }
        clickMonitors = [local, global].compactMap { $0 }
    }

    private func stopClickMonitoring() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors.removeAll()
    }

    private func dismiss(for event: NSEvent) {
        guard popover.isShown else { return }
        guard let window = event.window else {
            closePopover()
            return
        }

        if window === statusItem.button?.window { return }
        if window === usageController.detailWindow { return }

        if window === usageController.view.window {
            usageController.dismissDetail(clickedAt: event.locationInWindow)
            return
        }
        closePopover()
    }

    @objc private func reloadMenu() {
        menuController.rebuild()
    }

    private func observeWorkspace() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(reloadMenu),
                                               name: NSColor.systemColorsDidChangeNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(closePopover),
                                               name: NSApplication.didResignActiveNotification,
                                               object: nil)

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(resume), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(resume), name: NSWorkspace.screensDidWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(pause), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(pause), name: NSWorkspace.screensDidSleepNotification, object: nil)
    }
}

extension StatusItemController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menuController.refreshDeviceItems()
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }
}

extension StatusItemController: AppMenuControllerDelegate {
    func appMenuDidChangeSpinnerAppearance(_ controller: AppMenuController) {
        reloadSpinner()
    }

    func appMenuDidRequestDisplayRefresh(_ controller: AppMenuController) {
        DisplayManager.shared.setNeedsRefresh()
    }

    func appMenuDidRequestQuit(_ controller: AppMenuController) {
        NSApp.terminate(nil)
    }
}
