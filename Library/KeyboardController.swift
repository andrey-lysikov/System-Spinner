//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

fileprivate enum MappingGroup: Hashable {
    case displayBrightness
    case keyboardBacklight
    case keyboardBacklightCustom
    case volume
}

enum KeyboardMediaKey: CaseIterable {
    struct HotKey {
        let keyCode: UInt32
        let identifier: UInt32
        let fineIdentifier: UInt32?
    }

    case brightnessDown
    case brightnessUp
    case keyboardBacklightDown
    case keyboardBacklightUp
    case mute
    case volumeDown
    case volumeUp

    fileprivate var group: MappingGroup {
        switch self {
        case .brightnessDown, .brightnessUp: .displayBrightness
        case .keyboardBacklightDown, .keyboardBacklightUp: .keyboardBacklight
        case .volumeDown, .volumeUp, .mute: .volume
        }
    }

    var sourceUsages: [UInt64] {
        switch self {
        case .brightnessDown: [hid(0x0C, 0x70), hid(0xFF01, 0x21), hid(0xFF, 0x05)]
        case .brightnessUp: [hid(0x0C, 0x6F), hid(0xFF01, 0x20), hid(0xFF, 0x04)]
        case .keyboardBacklightDown: [hid(0x0C, 0x7A), hid(0x0C, 0xCF)]
        case .keyboardBacklightUp: [hid(0x0C, 0x79), hid(0x01, 0x9B)]
        case .mute: [hid(0x0C, 0xE2)]
        case .volumeDown: [hid(0x0C, 0xEA)]
        case .volumeUp: [hid(0x0C, 0xE9)]
        }
    }

    var targetUsage: UInt64 {
        switch self {
        case .brightnessDown: hid(0x07, 0x69)
        case .brightnessUp: hid(0x07, 0x6A)
        case .keyboardBacklightDown: hid(0x07, 0x6E)
        case .keyboardBacklightUp: hid(0x07, 0x6F)
        case .mute: hid(0x07, 0x6B)
        case .volumeDown: hid(0x07, 0x6C)
        case .volumeUp: hid(0x07, 0x6D)
        }
    }

    var hotKeys: [HotKey] {
        switch self {
        case .brightnessDown:
            [HotKey(keyCode: UInt32(kVK_F14), identifier: 1, fineIdentifier: 3)]
        case .brightnessUp:
            [HotKey(keyCode: UInt32(kVK_F15), identifier: 2, fineIdentifier: 4)]
        case .keyboardBacklightDown:
            [HotKey(keyCode: UInt32(kVK_F19), identifier: 5, fineIdentifier: 7)]
        case .keyboardBacklightUp:
            [HotKey(keyCode: UInt32(kVK_F20), identifier: 6, fineIdentifier: 8)]
        case .volumeDown:
            [HotKey(keyCode: UInt32(kVK_F17), identifier: 9, fineIdentifier: 11)]
        case .volumeUp:
            [HotKey(keyCode: UInt32(kVK_F18), identifier: 10, fineIdentifier: 12)]
        case .mute:
            [HotKey(keyCode: UInt32(kVK_F16), identifier: 13, fineIdentifier: nil)]
        }
    }
}

@MainActor
final class KeyboardController {
    static let shared = KeyboardController()

    private struct HotKeyBinding {
        let action: KeyboardMediaKey
        let fine: Bool
    }

    private struct CallbackBox: @unchecked Sendable {
        let owner: KeyboardController
        let event: EventRef
    }

    private struct RemappedService {
        let registryID: UInt64
        let product: String
        let originalMapping: [MappingEntry]
    }

    private struct MappingService {
        let registryID: UInt64
        let product: String
        let currentMapping: [MappingEntry]
    }

    private typealias MappingEntry = [String: Any]
    private typealias CopyIDs = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
    private typealias BoolForKeyboard = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias BrightnessForKeyboard = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetBrightness = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias AutoBrightnessEnabled = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias SetAutoBrightnessEnabled = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool

    nonisolated private static let mediaHotKeySignature = OSType(0x5353_4E52)
    private static let frameworkPath = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
    private static let copyIDsSelector = Selector(("copyKeyboardBacklightIDs"))
    private static let isBuiltInSelector = Selector(("isKeyboardBuiltIn:"))
    private static let brightnessSelector = Selector(("brightnessForKeyboard:"))
    private static let setBrightnessSelector = Selector(("setBrightness:forKeyboard:"))
    private static let autoBrightnessEnabledSelector = Selector(("isAutoBrightnessEnabled:"))
    private static let setAutoBrightnessEnabledSelector = Selector(("setAutoBrightnessEnabled:forKeyboard:"))

    private static let keyboardBacklightDownUsage = hid(0xFF, 0x09)
    private static let keyboardBacklightUpUsage = hid(0xFF, 0x08)
    private static let serviceUpdateDelay: TimeInterval = 0.5
    private static let serviceChangedCallback: IOServiceMatchingCallback = { context, iterator in
        while case let entry = IOIteratorNext(iterator), entry != IO_OBJECT_NULL {
            IOObjectRelease(entry)
        }
        guard let context else { return }

        let controller = Unmanaged<KeyboardController>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                controller.scheduleServiceUpdate()
            }
        }
    }

    private let preferences = Preferences.shared
    private let client: NSObject?
    private var lastKeyboardID: UInt64?

    private var remappedServices: [RemappedService] = []
    private var mappedServiceIDs: Set<UInt64> = []
    private var groups: Set<MappingGroup> = []
    private var hotKeys: [EventHotKeyRef] = []
    private var hotKeyBindings: [UInt32: HotKeyBinding] = [:]
    private var eventHandler: EventHandlerRef?
    private var spotlightEventHandler: EventHandlerRef?
    private var spotlightHotKey: EventHotKeyRef?
    private var pendingSpotlightHotkeyChoice: SpotlightHotkeyChoice?
    private(set) var activeSpotlightHotkeyChoice: SpotlightHotkeyChoice?
    var spotlightConflictProvider: ((SpotlightHotkeyChoice) -> SystemHotkeyConflict?)?
    private var signalSources: [DispatchSourceSignal] = []
    private var hidNotificationPort: IONotificationPortRef?
    private var addedServicesIterator = io_iterator_t()
    private var removedServicesIterator = io_iterator_t()
    private var pendingServiceUpdate: DispatchWorkItem?
    private var didInstallSignalHandlers = false
    private var didInstallServiceObservers = false

    private init() {
        dlopen(Self.frameworkPath, RTLD_LAZY)

        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            client = nil
            return
        }

        let instance = type.init()
        let selectors = [Self.copyIDsSelector, Self.brightnessSelector, Self.setBrightnessSelector]
        client = selectors.allSatisfy { instance.responds(to: $0) } ? instance : nil
    }

    func update() {
        installSignalHandlersIfNeeded()
        installServiceObserversIfNeeded()

        var requested: Set<MappingGroup> = []
        if Self.shouldRemapBrightness(alwaysUsesCustomOSD: preferences.alwaysUsesCustomOSD, hasExternalDisplay: DisplayManager.shared.hasExternalDisplay) {
            requested.insert(.displayBrightness)
        }
        if preferences.usesKeyboardBacklightKeys, isAvailable {
            requested.insert(preferences.alwaysUsesCustomOSD ? .keyboardBacklightCustom : .keyboardBacklight)
        }
        if preferences.alwaysUsesCustomOSD || DisplayManager.shared.hasExternalAudioOutput {
            requested.insert(.volume)
        }

        let services = mappingServices()
        let serviceIDs = Set(services.map(\.registryID))
        let groupsChanged = requested != groups
        guard Self.needsMappingUpdate(groupsChanged: groupsChanged, currentServiceIDs: serviceIDs, mappedServiceIDs: mappedServiceIDs) else { return }
        if groupsChanged {
            stop()
            groups = requested
        }
        guard !requested.isEmpty else { return }

        let actions = KeyboardMediaKey.allCases.filter { action in
            if action.group == .keyboardBacklight {
                return requested.contains(.keyboardBacklight) || requested.contains(.keyboardBacklightCustom)
            }
            return requested.contains(action.group)
        }
        let hotKeyActions = actions.filter {
            $0.group != .keyboardBacklight || requested.contains(.keyboardBacklightCustom)
        }
        do {
            try installMappings(for: actions, services: services)
            mappedServiceIDs = serviceIDs
            if groupsChanged, !hotKeyActions.isEmpty, !installHotKeys(hotKeyActions) {
                stop()
            }
        } catch {
            stop()
        }
    }

    nonisolated static func needsMappingUpdate(groupsChanged: Bool, currentServiceIDs: Set<UInt64>, mappedServiceIDs: Set<UInt64>) -> Bool {
        groupsChanged || currentServiceIDs != mappedServiceIDs
    }

    nonisolated static func shouldRemapBrightness(alwaysUsesCustomOSD: Bool, hasExternalDisplay: Bool) -> Bool {
        alwaysUsesCustomOSD || hasExternalDisplay
    }

    nonisolated static func isKeyboardBacklightAvailable(hasKeyboard: Bool, hasBuiltInAppleDisplay: Bool) -> Bool {
        hasKeyboard && hasBuiltInAppleDisplay
    }

    nonisolated static func isMediaHotKey(signature: UInt32) -> Bool {
        signature == mediaHotKeySignature
    }

    func stop() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        hotKeyBindings.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
        eventHandler = nil

        for item in remappedServices {
            try? setUserKeyMapping(item.originalMapping, matching: item.product)
        }
        remappedServices.removeAll()
        mappedServiceIDs = []
        groups = []
    }

    private func installSignalHandlersIfNeeded() {
        guard !didInstallSignalHandlers else { return }
        didInstallSignalHandlers = true

        for value in [SIGTERM, SIGINT, SIGHUP] {
            signal(value, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: value, queue: .main)
            source.setEventHandler { [weak self] in
                self?.stop()
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func installServiceObserversIfNeeded() {
        guard !didInstallServiceObservers, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        didInstallServiceObservers = true
        hidNotificationPort = port

        let source = IONotificationPortGetRunLoopSource(port).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, CFRunLoopMode.defaultMode)

        let context = Unmanaged.passUnretained(self).toOpaque()
        observeServiceChanges(notification: kIOFirstMatchNotification, iterator: &addedServicesIterator, port: port, context: context)
        observeServiceChanges(notification: kIOTerminatedNotification, iterator: &removedServicesIterator, port: port, context: context)
    }

    private func observeServiceChanges(notification: String, iterator: inout io_iterator_t, port: IONotificationPortRef, context: UnsafeMutableRawPointer) {
        let status = IOServiceAddMatchingNotification(
            port,
            notification,
            IOServiceMatching("IOHIDEventService"),
            Self.serviceChangedCallback,
            context,
            &iterator
        )
        guard status == kIOReturnSuccess else { return }
        Self.serviceChangedCallback(context, iterator)
    }

    private func scheduleServiceUpdate() {
        pendingServiceUpdate?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingServiceUpdate = nil
            self?.update()
        }
        pendingServiceUpdate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.serviceUpdateDelay, execute: work)
    }

    private func mappingServices() -> [MappingService] {
        let system = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        return withExtendedLifetime(system) {
            guard let serviceList = IOHIDEventSystemClientCopyServices(system) else { return [] }

            let allServices = (0 ..< CFArrayGetCount(serviceList)).map {
                unsafeBitCast(CFArrayGetValueAtIndex(serviceList, $0), to: IOHIDServiceClient.self)
            }
            let keyboardProducts = Set(allServices.compactMap { service -> String? in
                guard IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 else { return nil }
                return IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String
            })

            return allServices.compactMap { service in
                let product = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String ?? ""
                let isKeyboard = IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0
                guard isKeyboard || keyboardProducts.contains(product) else { return nil }

                let registryID = (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value ?? 0
                let original = IOHIDServiceClientCopyProperty(service, kIOHIDUserKeyUsageMapKey as CFString)
                let currentMapping = original as? [MappingEntry] ?? []
                return MappingService(registryID: registryID, product: product, currentMapping: currentMapping)
            }
        }
    }

    private func installMappings(for actions: [KeyboardMediaKey], services: [MappingService]) throws {
        let entries = mappingEntries(for: actions)
        guard !entries.isEmpty else { return }

        remappedServices.removeAll { item in
            !services.contains { $0.registryID == item.registryID }
        }

        for item in services {
            let sourceKey = kIOHIDKeyboardModifierMappingSrcKey as String
            let managedSources = Self.managedSources
            var mapping = item.currentMapping.filter { entry in
                guard let source = entry[sourceKey] as? NSNumber else { return true }
                return !managedSources.contains(source.uint64Value)
            }
            let originalMapping = mapping
            mapping.append(contentsOf: entries)

            try setUserKeyMapping(mapping, matching: item.product)
            remappedServices.removeAll { $0.registryID == item.registryID }
            remappedServices.append(RemappedService(registryID: item.registryID, product: item.product, originalMapping: originalMapping))
        }
    }

    private func mappingEntries(for actions: [KeyboardMediaKey]) -> [MappingEntry] {
        let sourceKey = kIOHIDKeyboardModifierMappingSrcKey as String
        let destinationKey = kIOHIDKeyboardModifierMappingDstKey as String
        return actions.flatMap { action in
            let targetUsage: UInt64
            if groups.contains(.keyboardBacklightCustom) {
                targetUsage = action.targetUsage
            } else {
                switch action {
                case .keyboardBacklightDown: targetUsage = Self.keyboardBacklightDownUsage
                case .keyboardBacklightUp: targetUsage = Self.keyboardBacklightUpUsage
                default: targetUsage = action.targetUsage
                }
            }

            return action.sourceUsages.map { source in
                [sourceKey: NSNumber(value: source), destinationKey: NSNumber(value: targetUsage)]
            }
        }
    }

    private func setUserKeyMapping(_ entries: [MappingEntry], matching product: String) throws {
        let payload = try JSONSerialization.data(withJSONObject: [kIOHIDUserKeyUsageMapKey as String: entries])
        var arguments = ["property"]
        if !product.isEmpty {
            let matching = try JSONSerialization.data(withJSONObject: ["Product": product])
            arguments.append(contentsOf: ["--matching", String(decoding: matching, as: UTF8.self)])
        }
        arguments.append(contentsOf: ["--set", String(decoding: payload, as: UTF8.self)])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.executableLoad)
        }
    }

    private static var managedSources: Set<UInt64> {
        Set(KeyboardMediaKey.allCases.flatMap(\.sourceUsages))
    }

    private func installHotKeys(_ actions: [KeyboardMediaKey]) -> Bool {
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<KeyboardController>.fromOpaque(context).takeUnretainedValue()
                let box = CallbackBox(owner: owner, event: event)
                return MainActor.assumeIsolated {
                    box.owner.handleHotKeyEvent(box.event)
                }
            },
            types.count,
            &types,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard status == noErr else { return false }

        for action in actions {
            for hotKey in action.hotKeys {
                guard registerHotKey(action, keyCode: hotKey.keyCode, identifier: hotKey.identifier, modifiers: 0, fine: false) else { return false }
                if let fineIdentifier = hotKey.fineIdentifier {
                    guard registerHotKey(action, keyCode: hotKey.keyCode, identifier: fineIdentifier, modifiers: UInt32(optionKey), fine: true) else { return false }
                }
            }
        }
        return true
    }

    private func registerHotKey(_ action: KeyboardMediaKey, keyCode: UInt32, identifier: UInt32, modifiers: UInt32, fine: Bool) -> Bool {
        let hotKeyID = EventHotKeyID(signature: Self.mediaHotKeySignature, id: identifier)
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr, let hotKey else { return false }

        hotKeys.append(hotKey)
        hotKeyBindings[identifier] = HotKeyBinding(action: action, fine: fine)
        return true
    }

    private func handleHotKeyEvent(_ event: EventRef) -> OSStatus {
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &identifier
        )
        guard status == noErr,
              Self.isMediaHotKey(signature: identifier.signature),
              let binding = hotKeyBindings[identifier.id]
        else {
            return OSStatus(eventNotHandledErr)
        }
        guard GetEventKind(event) == UInt32(kEventHotKeyPressed) else { return noErr }

        switch binding.action {
        case .brightnessDown:
            DisplayManager.shared.setBrightness(isUp: false, fine: binding.fine)
        case .brightnessUp:
            DisplayManager.shared.setBrightness(isUp: true, fine: binding.fine)
        case .keyboardBacklightDown:
            adjust(isUp: false, fine: binding.fine)
        case .keyboardBacklightUp:
            adjust(isUp: true, fine: binding.fine)
        case .volumeDown:
            DisplayManager.shared.setVolume(isUp: false, fine: binding.fine)
        case .volumeUp:
            DisplayManager.shared.setVolume(isUp: true, fine: binding.fine)
        case .mute:
            DisplayManager.shared.toggleMute()
        }
        return noErr
    }

    public var isAvailable: Bool {
        Self.isKeyboardBacklightAvailable(
            hasKeyboard: keyboardID != nil,
            hasBuiltInAppleDisplay: DisplayManager.shared.hasBuiltInAppleDisplay
        )
    }

    public var brightness: Float {
        guard let client, let keyboardID,
              let method = client.method(for: Self.brightnessSelector)
        else {
            return 0
        }

        let read = unsafeBitCast(method, to: BrightnessForKeyboard.self)
        return read(client, Self.brightnessSelector, keyboardID) * 100
    }

    public var isAutoBrightnessEnabled: Bool {
        guard let client, let keyboardID,
              let method = client.method(for: Self.autoBrightnessEnabledSelector)
        else {
            return false
        }

        let read = unsafeBitCast(method, to: AutoBrightnessEnabled.self)
        return read(client, Self.autoBrightnessEnabledSelector, keyboardID)
    }

    @discardableResult
    public func setAutoBrightnessEnabled(_ enabled: Bool) -> Bool {
        guard let client, let keyboardID,
              let method = client.method(for: Self.setAutoBrightnessEnabledSelector)
        else {
            return false
        }

        let write = unsafeBitCast(method, to: SetAutoBrightnessEnabled.self)
        return write(client, Self.setAutoBrightnessEnabledSelector, enabled, keyboardID)
    }

    public var savedAutoBrightnessState: Bool? {
        guard let keyboardID else { return nil }
        return UserDefaults.standard.object(forKey: "autoBrightness.\(keyboardID)") as? Bool
    }

    public func setSavedAutoBrightnessState(_ enabled: Bool?) {
        guard let keyboardID else { return }

        if let enabled {
            UserDefaults.standard.set(enabled, forKey: "autoBrightness.\(keyboardID)")
        } else {
            UserDefaults.standard.removeObject(forKey: "autoBrightness.\(keyboardID)")
        }
    }

    @discardableResult
    public func setBrightness(_ value: Float) -> Bool {
        guard isAvailable, let keyboardID, applyBrightness(value) else { return false }
        preferences.setKeyboardBacklight(value, forKeyboard: keyboardID)
        return true
    }

    public func adjust(isUp: Bool, fine: Bool = false) {
        guard isAvailable else { return }

        let scale = preferences.adjustmentScale(fine: fine)
        let value = scale.next(from: brightness, isUp: isUp)
        guard setBrightness(value) else { return }

        OSDController.shared.show(value: value, kind: .keyboardBacklight, scale: scale)
    }

    public func syncBrightness() {
        guard isAvailable else { return }
        let current = keyboardID
        defer { lastKeyboardID = current }

        guard let current else { return }

        guard current != lastKeyboardID else {
            let level = brightness
            if level > 0 {
                preferences.setKeyboardBacklight(level, forKeyboard: current)
            }
            return
        }

        guard preferences.usesKeyboardBacklightKeys,
              let saved = preferences.keyboardBacklight(forKeyboard: current)
        else {
            return
        }

        applyBrightness(saved)
    }

    @discardableResult
    private func applyBrightness(_ value: Float) -> Bool {
        guard let client, let keyboardID,
              let method = client.method(for: Self.setBrightnessSelector)
        else {
            return false
        }

        let write = unsafeBitCast(method, to: SetBrightness.self)
        return write(client, Self.setBrightnessSelector, value / 100, keyboardID)
    }

    private var keyboardID: UInt64? {
        guard let client, let method = client.method(for: Self.copyIDsSelector) else { return nil }

        let copyIDs = unsafeBitCast(method, to: CopyIDs.self)
        guard let identifiers = copyIDs(client, Self.copyIDsSelector)?.takeRetainedValue() as? [NSNumber],
              !identifiers.isEmpty
        else {
            return nil
        }

        if let builtIn = identifiers.first(where: { isBuiltIn($0.uint64Value) }) {
            return builtIn.uint64Value
        }

        return identifiers.first?.uint64Value
    }

    private func isBuiltIn(_ identifier: UInt64) -> Bool {
        guard let client, let method = client.method(for: Self.isBuiltInSelector) else { return false }

        let check = unsafeBitCast(method, to: BoolForKeyboard.self)
        return check(client, Self.isBuiltInSelector, identifier)
    }
}

extension KeyboardController {
    private static let spotlightHotkeySignature = OSType(0x5350_4F54)
    private static let spotlightHotkeyID: UInt32 = 1

    func startSpotlightHotkey() {
        guard preferences.usesCustomSpotlight else { return }
        let choice = SpotlightHotkeyChoice(rawValue: preferences.customSpotlightHotkey) ?? .command
        applySpotlightHotkey(choice, notify: false)
    }

    func stopSpotlightHotkey() {
        pendingSpotlightHotkeyChoice = nil
        unregisterSpotlightHotkey()
        if let spotlightEventHandler {
            RemoveEventHandler(spotlightEventHandler)
        }
        spotlightEventHandler = nil
    }

    @discardableResult
    func selectSpotlightHotkey(_ choice: SpotlightHotkeyChoice) -> Bool {
        applySpotlightHotkey(choice, notify: true)
    }

    func retrySpotlightHotkey() {
        guard preferences.usesCustomSpotlight, let pendingSpotlightHotkeyChoice else { return }
        applySpotlightHotkey(pendingSpotlightHotkeyChoice, notify: false)
    }

    @discardableResult
    private func applySpotlightHotkey(_ choice: SpotlightHotkeyChoice, notify: Bool) -> Bool {
        guard preferences.usesCustomSpotlight else { return false }
        if activeSpotlightHotkeyChoice == choice, spotlightHotKey != nil {
            pendingSpotlightHotkeyChoice = nil
            return true
        }
        let conflict: SystemHotkeyConflict?
        if let spotlightConflictProvider {
            conflict = spotlightConflictProvider(choice)
        } else {
            conflict = Self.systemSpotlightConflict(for: choice)
        }
        if let conflict {
            pendingSpotlightHotkeyChoice = choice
            if notify { notifySpotlightHotkeyFailure(choice, conflict: conflict) }
            return false
        }
        guard installSpotlightHandlerIfNeeded() else {
            pendingSpotlightHotkeyChoice = choice
            if notify { notifySpotlightHotkeyFailure(choice, conflict: Self.systemSpotlightConflict(for: choice)) }
            return false
        }

        let identifier = EventHotKeyID(signature: Self.spotlightHotkeySignature, id: Self.spotlightHotkeyID)
        var replacement: EventHotKeyRef?
        let status = RegisterEventHotKey(
            choice.keyCode,
            choice.carbonModifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &replacement
        )
        guard status == noErr, let replacement else {
            pendingSpotlightHotkeyChoice = choice
            if notify { notifySpotlightHotkeyFailure(choice, conflict: Self.systemSpotlightConflict(for: choice)) }
            return false
        }

        if let spotlightHotKey {
            UnregisterEventHotKey(spotlightHotKey)
        }
        spotlightHotKey = replacement
        activeSpotlightHotkeyChoice = choice
        pendingSpotlightHotkeyChoice = nil
        preferences.customSpotlightHotkey = choice.rawValue
        return true
    }

    private func installSpotlightHandlerIfNeeded() -> Bool {
        guard spotlightEventHandler == nil else { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), Self.spotlightHotkeyCallback, 1, &spec, nil, &spotlightEventHandler)
        guard status == noErr else {
            spotlightEventHandler = nil
            return false
        }
        return true
    }

    private func unregisterSpotlightHotkey() {
        if let spotlightHotKey {
            UnregisterEventHotKey(spotlightHotKey)
        }
        spotlightHotKey = nil
        activeSpotlightHotkeyChoice = nil
    }

    private static let spotlightHotkeyCallback: EventHandlerUPP = { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &identifier
        )
        guard status == noErr, identifier.signature == spotlightHotkeySignature, identifier.id == spotlightHotkeyID else {
            return OSStatus(eventNotHandledErr)
        }
        Task { @MainActor in
            SpotlightPanelController.shared.toggle()
        }
        return noErr
    }

    private func notifySpotlightHotkeyFailure(_ choice: SpotlightHotkeyChoice, conflict: SystemHotkeyConflict?) {
        let reason: String
        if conflict == nil {
            reason = localizedString("The shortcut is already in use by another application or macOS.")
        } else {
            switch choice {
            case .control:
                reason = localizedString("Disable Control+Space for Spotlight and input source switching in Keyboard Shortcuts, then select it again.")
            case .command:
                reason = localizedString("Disable Command+Space for Spotlight and input source switching in Keyboard Shortcuts, then select it again.")
            }
        }
        NotificationService.shared.send(
            title: String(format: localizedString("Couldn't use %@"), choice.title),
            body: reason,
            action: .openKeyboardShortcuts
        )
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated static func systemSpotlightConflict(for choice: SpotlightHotkeyChoice, defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.symbolichotkeys")) -> SystemHotkeyConflict? {
        let expected = choice == .control ? 262_144 : 1_048_576
        let entries: [(key: String, conflict: SystemHotkeyConflict)] = [("64", .spotlight), ("60", .inputSource)]
        guard let hotkeys = defaults?.dictionary(forKey: "AppleSymbolicHotKeys") else { return nil }
        for entry in entries {
            guard let raw = hotkeys[entry.key] as? [String: Any],
                  (raw["enabled"] as? NSNumber)?.boolValue == true,
                  let value = raw["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [NSNumber],
                  parameters.count >= 3,
                  parameters[1].intValue == kVK_Space,
                  parameters[2].intValue == expected
            else { continue }
            return entry.conflict
        }
        return nil
    }
}

enum SystemHotkeyConflict: Equatable {
    case spotlight
    case inputSource
}

private func hid(_ page: UInt64, _ usage: UInt64) -> UInt64 {
    (page << 32) | usage
}
