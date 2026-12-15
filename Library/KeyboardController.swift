//  Copyright © (yu) zmlabs, AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

@MainActor
final class KeyboardController {
    static let shared = KeyboardController()

    private enum MappingGroup: Hashable {
        case displayBrightness
        case keyboardBacklight
        case keyboardBacklightCustom
        case volume
    }

    private enum MediaAction: CaseIterable {
        case brightnessDown
        case brightnessUp
        case keyboardBacklightDown
        case keyboardBacklightUp
        case mute
        case volumeDown
        case volumeUp

        var group: MappingGroup {
            switch self {
            case .brightnessDown, .brightnessUp: .displayBrightness
            case .keyboardBacklightDown, .keyboardBacklightUp: .keyboardBacklight
            case .volumeDown, .volumeUp, .mute: .volume
            }
        }

        var sources: [UInt64] {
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

        var keyCode: UInt32 {
            switch self {
            case .brightnessDown: UInt32(kVK_F14)
            case .brightnessUp: UInt32(kVK_F15)
            case .keyboardBacklightDown: UInt32(kVK_F19)
            case .keyboardBacklightUp: UInt32(kVK_F20)
            case .mute: UInt32(kVK_F16)
            case .volumeDown: UInt32(kVK_F17)
            case .volumeUp: UInt32(kVK_F18)
            }
        }

        var identifier: UInt32 {
            switch self {
            case .brightnessDown: 1
            case .brightnessUp: 2
            case .keyboardBacklightDown: 5
            case .keyboardBacklightUp: 6
            case .volumeDown: 9
            case .volumeUp: 10
            case .mute: 13
            }
        }

        var fineIdentifier: UInt32? {
            switch self {
            case .brightnessDown: 3
            case .brightnessUp: 4
            case .keyboardBacklightDown: 7
            case .keyboardBacklightUp: 8
            case .volumeDown: 11
            case .volumeUp: 12
            case .mute: nil
            }
        }
    }

    private struct HotKeyBinding {
        let action: MediaAction
        let fine: Bool
    }

    private struct CallbackBox: @unchecked Sendable {
        let owner: KeyboardController
        let event: EventRef
    }

    private struct RemappedService {
        let product: String
        let originalMapping: [MappingEntry]
    }

    private typealias MappingEntry = [String: Any]
    private typealias CopyIDs = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
    private typealias BoolForKeyboard = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias BrightnessForKeyboard = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetBrightness = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias AutoBrightnessEnabled = @convention(c) (AnyObject, Selector, UInt64) -> Bool
    private typealias SetAutoBrightnessEnabled = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool

    private static let frameworkPath = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
    private static let copyIDsSelector = Selector(("copyKeyboardBacklightIDs"))
    private static let isBuiltInSelector = Selector(("isKeyboardBuiltIn:"))
    private static let brightnessSelector = Selector(("brightnessForKeyboard:"))
    private static let setBrightnessSelector = Selector(("setBrightness:forKeyboard:"))
    private static let autoBrightnessEnabledSelector = Selector(("isAutoBrightnessEnabled:"))
    private static let setAutoBrightnessEnabledSelector = Selector(("setAutoBrightnessEnabled:forKeyboard:"))

    private static let keyboardBacklightDownUsage = hid(0xFF, 0x09)
    private static let keyboardBacklightUpUsage = hid(0xFF, 0x08)

    private let preferences = Preferences.shared
    private let client: NSObject?
    private var lastKeyboardID: UInt64?

    private var remappedServices: [RemappedService] = []
    private var groups: Set<MappingGroup> = []
    private var hotKeys: [EventHotKeyRef] = []
    private var hotKeyBindings: [UInt32: HotKeyBinding] = [:]
    private var eventHandler: EventHandlerRef?
    private var signalSources: [DispatchSourceSignal] = []
    private var didInstallSignalHandlers = false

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

        var requested: Set<MappingGroup> = []
        if preferences.alwaysUsesCustomOSD || DisplayManager.shared.hasBrightnessControl() {
            requested.insert(.displayBrightness)
        }
        if preferences.usesKeyboardBacklightKeys, isAvailable {
            requested.insert(preferences.alwaysUsesCustomOSD ? .keyboardBacklightCustom : .keyboardBacklight)
        }
        if preferences.alwaysUsesCustomOSD || DisplayManager.shared.hasExternalAudioOutput {
            requested.insert(.volume)
        }

        guard requested != groups else { return }
        stop()
        groups = requested
        guard !requested.isEmpty else { return }

        let actions = MediaAction.allCases.filter { action in
            if action.group == .keyboardBacklight {
                return requested.contains(.keyboardBacklight) || requested.contains(.keyboardBacklightCustom)
            }
            return requested.contains(action.group)
        }
        let hotKeyActions = actions.filter {
            $0.group != .keyboardBacklight || requested.contains(.keyboardBacklightCustom)
        }
        do {
            try installMappings(for: actions)
            if !hotKeyActions.isEmpty, !installHotKeys(hotKeyActions) {
                stop()
            }
        } catch {
            stop()
        }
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

    private func installMappings(for actions: [MediaAction]) throws {
        let system = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let serviceList = IOHIDEventSystemClientCopyServices(system) else { return }

        let allServices = (0 ..< CFArrayGetCount(serviceList)).map {
            unsafeBitCast(CFArrayGetValueAtIndex(serviceList, $0), to: IOHIDServiceClient.self)
        }
        let keyboardProducts = Set(allServices.compactMap { service -> String? in
            guard IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0 else { return nil }
            return IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String
        })

        let entries = mappingEntries(for: actions)
        guard !entries.isEmpty else { return }

        for service in allServices {
            let product = IOHIDServiceClientCopyProperty(service, "Product" as CFString) as? String ?? ""
            let isKeyboard = IOHIDServiceClientConformsTo(service, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Keyboard)) != 0
            guard isKeyboard || keyboardProducts.contains(product) else { continue }

            let original = IOHIDServiceClientCopyProperty(service, kIOHIDUserKeyUsageMapKey as CFString)
            let current = original as? [MappingEntry] ?? []
            let sourceKey = kIOHIDKeyboardModifierMappingSrcKey as String
            let managedSources = Self.managedSources
            var mapping = current.filter { entry in
                guard let source = entry[sourceKey] as? NSNumber else { return true }
                return !managedSources.contains(source.uint64Value)
            }
            let originalMapping = mapping
            mapping.append(contentsOf: entries)

            try setUserKeyMapping(mapping, matching: product)
            remappedServices.append(RemappedService(product: product, originalMapping: originalMapping))
        }
    }

    private func mappingEntries(for actions: [MediaAction]) -> [MappingEntry] {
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

            return action.sources.map { source in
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
        Set(MediaAction.allCases.flatMap(\.sources))
    }

    private func installHotKeys(_ actions: [MediaAction]) -> Bool {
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
            guard registerHotKey(action, identifier: action.identifier, modifiers: 0, fine: false) else { return false }
            if let fineIdentifier = action.fineIdentifier {
                guard registerHotKey(action, identifier: fineIdentifier, modifiers: UInt32(optionKey), fine: true) else { return false }
            }
        }
        return true
    }

    private func registerHotKey(_ action: MediaAction, identifier: UInt32, modifiers: UInt32, fine: Bool) -> Bool {
        let hotKeyID = EventHotKeyID(signature: 0x5353_4E52, id: identifier)
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(action.keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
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
        guard status == noErr, let binding = hotKeyBindings[identifier.id] else {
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
        keyboardID != nil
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
        guard let keyboardID, applyBrightness(value) else { return false }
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

private func hid(_ page: UInt64, _ usage: UInt64) -> UInt64 {
    (page << 32) | usage
}
