//  Copyright © MonitorControl. JoniVR, theOneyouseek, waydabber, AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Cocoa
import IOKit

@MainActor
class Display: Equatable {
    public let identifier: CGDirectDisplayID
    public var name: String

    nonisolated public static func == (lhs: Display, rhs: Display) -> Bool {
        lhs.identifier == rhs.identifier
    }

    init(_ identifier: CGDirectDisplayID, name: String) {
        self.identifier = identifier
        self.name = name
    }

    public func isBuiltIn() -> Bool {
        CGDisplayIsBuiltin(identifier) != 0
    }

    public func hasVolumeControl() -> Bool {
        name == AudioOutput.name(of: AudioOutput.defaultDeviceID)
    }

    public func getCurrentBrightness() -> Float? {
        nil
    }

    public func getCurrentVolume() -> Float? {
        let volume = AudioOutput.volume(of: AudioOutput.defaultDeviceID) * 100
        return volume >= 0 ? volume : nil
    }

    public func setBrightness(valueBrightness: Float) {}

    public func setVolume(valueVolume: Float) {
        AudioOutput.setVolume(valueVolume / 100, for: AudioOutput.defaultDeviceID)
    }
}

@MainActor
final class AppleDisplay: Display {
    private let displayQueue: DispatchQueue

    override init(_ identifier: CGDirectDisplayID, name: String) {
        displayQueue = DispatchQueue(label: "displayQueue-\(identifier)")
        super.init(identifier, name: name)
    }

    override func getCurrentBrightness() -> Float? {
        var brightness: Float = 0
        guard DisplayServicesGetBrightness(identifier, &brightness) == 0 else { return nil }
        return brightness * 100
    }

    override func setBrightness(valueBrightness: Float) {
        let identifier = identifier
        displayQueue.async {
            _ = DisplayServicesSetBrightness(identifier, valueBrightness / 100)
        }
    }
}

@MainActor
final class OtherDisplay: Display {
    enum Command: UInt8 {
        case luminance = 0x10
        case audioSpeakerVolume = 0x62
        case audioMute = 0x8D

        static let brightness = luminance
    }

    var ddcService: IOAVService?

    private(set) var supportsAudioMute = false
    private(set) var currentBrightness: Float?
    private(set) var maximumBrightness: UInt16?
    private(set) var currentVolume: Float?
    private(set) var maximumVolume: UInt16?
    private(set) var lastNonZeroVolume: Float?

    private var lastSentValue: [Command: UInt16] = [:]
    private var pendingValues: [Command: UInt16] = [:]
    private var pendingTasks: [Command: DispatchWorkItem] = [:]
    private var writingCommands: Set<Command> = []

    override func getCurrentBrightness() -> Float? {
        currentBrightness
    }

    override func getCurrentVolume() -> Float? {
        if name == AudioOutput.name(of: AudioOutput.defaultDeviceID) {
            return currentVolume
        }
        return super.getCurrentVolume()
    }

    override func setBrightness(valueBrightness: Float) {
        guard currentBrightness != nil else { return }
        writeDDCValues(command: .brightness, value: rawValue(valueBrightness, maximum: maximumBrightness))
    }

    override func setVolume(valueVolume: Float) {
        guard name == AudioOutput.name(of: AudioOutput.defaultDeviceID) else {
            super.setVolume(valueVolume: valueVolume)
            return
        }
        guard currentVolume != nil else { return }
        writeDDCValues(command: .audioSpeakerVolume, value: rawValue(valueVolume, maximum: maximumVolume))
    }

    func refreshLevels() {
        currentBrightness = nil
        currentVolume = nil

        let box = ServiceBox(service: ddcService)
        DisplayManager.shared.globalDDCQueue.async { [weak self] in
            let brightness = DDC.read(service: box.service, command: Command.brightness.rawValue)
            let volume = DDC.read(service: box.service, command: Command.audioSpeakerVolume.rawValue)
            let audioMute = DDC.read(service: box.service, command: Command.audioMute.rawValue)

            Task { @MainActor in
                guard let self else { return }
                self.updateLevels(brightness: brightness, volume: volume, audioMute: audioMute)
                DisplayManager.shared.levelsDidUpdate()
            }
        }
    }

    private func updateLevels(brightness: DDC.ReadResult?, volume: DDC.ReadResult?, audioMute: DDC.ReadResult?) {
        if let brightness {
            maximumBrightness = brightness.maximum
            currentBrightness = Self.normalized(brightness)
        }
        if let volume {
            maximumVolume = volume.maximum
            currentVolume = Self.normalized(volume)
            if let currentVolume, currentVolume > 0 {
                lastNonZeroVolume = currentVolume
            }
        }
        supportsAudioMute = audioMute != nil
    }

    private static func normalized(_ result: DDC.ReadResult) -> Float? {
        guard result.maximum > 0 else { return nil }
        return min(max(Float(result.current) / Float(result.maximum) * 100, 0), 100)
    }

    func setMuted(_ muted: Bool) {
        guard currentVolume != nil else { return }

        if supportsAudioMute {
            writeDDCValues(command: .audioMute, value: muted ? 1 : 0)
            return
        }

        if muted {
            if let currentVolume, currentVolume > 0 {
                lastNonZeroVolume = currentVolume
                setVolume(valueVolume: 0)
            }
        } else if let lastNonZeroVolume {
            setVolume(valueVolume: lastNonZeroVolume)
        }
    }

    private func rawValue(_ value: Float, maximum: UInt16?) -> UInt16 {
        let maximum = maximum ?? 100
        return UInt16((min(max(value, 0), 100) / 100 * Float(maximum)).rounded())
    }

    private struct ServiceBox: @unchecked Sendable {
        let service: IOAVService?
    }

    private func writeDDCValues(command: Command, value: UInt16) {
        guard lastSentValue[command] != value, pendingValues[command] != value else { return }
        pendingValues[command] = value
        scheduleWrite(command)
    }

    private func scheduleWrite(_ command: Command) {
        pendingTasks[command]?.cancel()
        guard !writingCommands.contains(command), pendingValues[command] != nil else { return }

        let work = DispatchWorkItem { [weak self] in
            self?.flush(command)
        }
        pendingTasks[command] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DisplayManager.shared.nextDDCWriteDelay(), execute: work)
    }

    private func flush(_ command: Command) {
        pendingTasks[command] = nil
        guard !writingCommands.contains(command), let value = pendingValues.removeValue(forKey: command) else { return }

        writingCommands.insert(command)
        DisplayManager.shared.markDDCWriteStarted()
        let box = ServiceBox(service: ddcService)

        DisplayManager.shared.globalDDCQueue.async { [weak self] in
            let success = DDC.write(service: box.service, command: command.rawValue, value: value)
            Task { @MainActor in
                self?.finishWrite(command, value: value, success: success)
            }
        }
    }

    private func finishWrite(_ command: Command, value: UInt16, success: Bool) {
        writingCommands.remove(command)

        if success {
            lastSentValue[command] = value
            switch command {
            case .luminance:
                if let maximumBrightness, maximumBrightness > 0 {
                    currentBrightness = Float(value) / Float(maximumBrightness) * 100
                }
            case .audioSpeakerVolume:
                if let maximumVolume, maximumVolume > 0 {
                    currentVolume = Float(value) / Float(maximumVolume) * 100
                    if let currentVolume, currentVolume > 0 {
                        lastNonZeroVolume = currentVolume
                    }
                }
            case .audioMute:
                break
            }
        }

        scheduleWrite(command)
    }
}

@MainActor
final class DisplayManager {
    public static let shared = DisplayManager()
    public let globalDDCQueue = DispatchQueue(label: "Global DDC queue")
    public var displays: [Display] = []
    var onDisplaysChanged: (([Display]) -> Void)?

    private let osd = OSDController.shared
    private let preferences = Preferences.shared
    private var pendingRefresh: DispatchWorkItem?
    private var lastDDCWriteDate: TimeInterval?
    private static let debounceDelay: TimeInterval = 1.0
    private static let ddcWriteInterval: TimeInterval = 0.04

    private init() {}

    func start() {
        CGDisplayRegisterReconfigurationCallback({ _, _, _ in
            DispatchQueue.main.async {
                DisplayManager.shared.setNeedsRefresh()
            }
        }, nil)
        AudioOutput.observeDefaultDeviceChanges {
            KeyboardController.shared.update()
        }
        setNeedsRefresh()
    }

    func setNeedsRefresh() {
        DispatchQueue.main.async { [self] in
            pendingRefresh?.cancel()

            let work = DispatchWorkItem { [weak self] in self?.refresh() }
            pendingRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounceDelay, execute: work)
        }
    }

    private func refresh() {
        configureDisplays { [weak self] displays in
            self?.onDisplaysChanged?(displays)

            KeyboardController.shared.update()
            KeyboardController.shared.syncBrightness()

            UpdateChecker.shared.check()
        }
    }

    static func getDisplayNameByID(displayID: CGDirectDisplayID) -> String {
        if let dictionary = (CoreDisplay_DisplayCreateInfoDictionary(displayID)?.takeRetainedValue() as NSDictionary?), let nameList = dictionary["DisplayProductName"] as? [String: String], var name = nameList[Locale.current.identifier] ?? nameList["en_US"] ?? nameList.first?.value {
            if CGDisplayIsInHWMirrorSet(displayID) != 0 || CGDisplayIsInMirrorSet(displayID) != 0 {
                let mirroredDisplayID = CGDisplayMirrorsDisplay(displayID)
                if mirroredDisplayID != 0, let dictionary = (CoreDisplay_DisplayCreateInfoDictionary(mirroredDisplayID)?.takeRetainedValue() as NSDictionary?), let nameList = dictionary["DisplayProductName"] as? [String: String], let mirroredName = nameList[Locale.current.identifier] ?? nameList["en_US"] ?? nameList.first?.value {
                    name.append(" | " + mirroredName)
                }
            }
            return name
        }
        return "Unknown"
    }

    private static func getDisplayRawNameByID(displayID: CGDirectDisplayID) -> String {
        if let dictionary = (CoreDisplay_DisplayCreateInfoDictionary(displayID)?.takeRetainedValue() as NSDictionary?), let nameList = dictionary["DisplayProductName"] as? [String: String], let name = nameList["en_US"] ?? nameList.first?.value {
            return name
        }
        return ""
    }

    private static func isDummy(displayID: CGDirectDisplayID) -> Bool {
        let vendorNumber = CGDisplayVendorNumber(displayID)
        let rawName = getDisplayRawNameByID(displayID: displayID)
        if rawName.lowercased().contains("dummy") || (self.isVirtual(displayID: displayID) && vendorNumber == UInt32(0xF0F0)) {
            return true
        }
        return false
    }

    private static func isVirtual(displayID: CGDirectDisplayID) -> Bool {
        var isVirtual = false
        if let dictionary = (CoreDisplay_DisplayCreateInfoDictionary(displayID)?.takeRetainedValue() as NSDictionary?) {
            let isVirtualDevice = dictionary["kCGDisplayIsVirtualDevice"] as? Bool
            let displayIsAirplay = dictionary["kCGDisplayIsAirPlay"] as? Bool
            if isVirtualDevice ?? displayIsAirplay ?? false {
                isVirtual = true
            }
        }
        return isVirtual
    }

    private static func isAppleDisplay(displayID: CGDirectDisplayID) -> Bool {
        if CGDisplayVendorNumber(displayID) != 1552 {
            return CGDisplayIsBuiltin(displayID) != 0
        } else {
            var brightness: Float = -1
            let ret = DisplayServicesGetBrightness(displayID, &brightness)
            if ret == 0, brightness >= 0 {
                return true
            }
        }
        return CGDisplayIsBuiltin(displayID) != 0
    }

    private func applyAVServices(_ serviceMatches: [DDC.ServiceMatch]) {
        for serviceMatch in serviceMatches {
            for otherDisplay in self.getOtherDisplays()
            where otherDisplay.identifier == serviceMatch.displayID && serviceMatch.service != nil {
                otherDisplay.ddcService = serviceMatch.service
                otherDisplay.refreshLevels()
            }
        }
    }

    func levelsDidUpdate() {
        onDisplaysChanged?(displays)
        KeyboardController.shared.update()
    }

    func nextDDCWriteDelay() -> TimeInterval {
        guard let lastDDCWriteDate else { return 0 }
        return max(0, Self.ddcWriteInterval - (Date.timeIntervalSinceReferenceDate - lastDDCWriteDate))
    }

    func markDDCWriteStarted() {
        lastDDCWriteDate = Date.timeIntervalSinceReferenceDate
    }

    private func configureDisplays(completion: (([Display]) -> Void)? = nil) {
        self.displays = []
        CGDisplayRestoreColorSyncSettings()
        var onlineDisplayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &onlineDisplayIDs, &displayCount) == .success else {
            completion?([])
            return
        }

        for onlineDisplayID in onlineDisplayIDs where onlineDisplayID != 0 {
            let name = DisplayManager.getDisplayNameByID(displayID: onlineDisplayID)
            let id = onlineDisplayID

            if !DisplayManager.isDummy(displayID: onlineDisplayID) && !DisplayManager.isVirtual(displayID: onlineDisplayID) {
                if DisplayManager.isAppleDisplay(displayID: onlineDisplayID) {
                    self.displays.append(AppleDisplay(id, name: "Apple " + name))
                } else {
                    self.displays.append(OtherDisplay(id, name: name))
                }
            }
        }

        completion?(self.displays)

        let displayIDs = self.getOtherDisplays().map { $0.identifier }
        globalDDCQueue.async {
            let matches = DDC.getServiceMatches(displayIDs: displayIDs)
            Task { @MainActor in
                DisplayManager.shared.applyAVServices(matches)
            }
        }
    }

    public func getOtherDisplays() -> [OtherDisplay] {
        self.displays.compactMap { $0 as? OtherDisplay }
    }

    public func hasBrightnessControl() -> Bool {
        displays.contains { $0.getCurrentBrightness() != nil }
    }

    var hasBuiltInAppleDisplay: Bool {
        displays.contains { $0 is AppleDisplay && $0.isBuiltIn() }
    }

    var hasExternalDisplay: Bool {
        displays.contains { !$0.isBuiltIn() }
    }

    var hasExternalAudioOutput: Bool {
        getOtherDisplays().contains { $0.hasVolumeControl() && $0.currentVolume != nil }
    }

    private var handlesVolumeKeys: Bool {
        preferences.alwaysUsesCustomOSD || hasExternalAudioOutput
    }

    public func toggleMute() {
        guard handlesVolumeKeys else { return }
        if getOtherDisplays().contains(where: { $0.hasVolumeControl() }), !hasExternalAudioOutput { return }

        let deviceID = AudioOutput.defaultDeviceID
        let shouldMute = !AudioOutput.isMuted(deviceID)

        if AudioOutput.setMuted(shouldMute, for: deviceID) {
            let volumeValue = max(AudioOutput.volume(of: deviceID) * 100, 0)
            osd.show(.volume(volumeValue, isMuted: shouldMute, scale: preferences.adjustmentScale()))
            return
        }

        for display in displays {
            if let otherDisplay = display as? OtherDisplay {
                guard let currentVolume = otherDisplay.currentVolume else { continue }
                otherDisplay.setMuted(shouldMute)
                osd.show(.volume(currentVolume, isMuted: shouldMute, scale: preferences.adjustmentScale()))
            } else if let currentVolume = display.getCurrentVolume(), currentVolume > 0 {
                osd.show(value: 0, kind: .volume, scale: preferences.adjustmentScale())
                display.setVolume(valueVolume: 0)
            }
        }

        return
    }

    @discardableResult
    public func setVolume(_ value: Float) -> Bool {
        guard handlesVolumeKeys else { return false }
        let volumeValue = min(max(value, 0), 100)

        if !hasExternalAudioOutput {
            let deviceID = AudioOutput.defaultDeviceID
            guard AudioOutput.volume(of: deviceID) >= 0 else { return false }
            AudioOutput.setVolume(volumeValue / 100, for: deviceID)
            return true
        }

        var didSetVolume = false
        for display in displays {
            guard display.getCurrentVolume() != nil else { continue }
            display.setVolume(valueVolume: volumeValue)
            didSetVolume = true
        }
        return didSetVolume
    }

    public func setVolume(isUp: Bool, fine: Bool = false) {
        guard handlesVolumeKeys else { return }

        let scale = preferences.adjustmentScale(fine: fine)

        if !hasExternalAudioOutput {
            let deviceID = AudioOutput.defaultDeviceID
            let currentVolume = AudioOutput.volume(of: deviceID) * 100
            guard currentVolume >= 0 else { return }

            let volumeValue = scale.next(from: currentVolume, isUp: isUp)
            AudioOutput.setVolume(volumeValue / 100, for: deviceID)
            osd.show(value: volumeValue, kind: .volume, scale: scale)
            return
        }

        for display in displays {
            guard let currentVolume = display.getCurrentVolume() else { continue }
            let volumeValue = scale.next(from: currentVolume, isUp: isUp)

            osd.show(value: volumeValue, kind: .volume, scale: scale)
            display.setVolume(valueVolume: volumeValue)
        }

        return
    }

    @discardableResult
    public func setBrightness(_ value: Float) -> Bool {
        guard hasBrightnessControl() || preferences.alwaysUsesCustomOSD else { return false }
        let brightnessValue = min(max(value, 0), 100)
        var didSetBrightness = false

        for display in displays {
            guard display.getCurrentBrightness() != nil else { continue }
            display.setBrightness(valueBrightness: brightnessValue)
            didSetBrightness = true
        }
        return didSetBrightness
    }

    public func setBrightness(isUp: Bool, fine: Bool = false) {
        let scale = preferences.adjustmentScale(fine: fine)

        if !hasBrightnessControl() && !preferences.alwaysUsesCustomOSD {
            return
        }

        for display in displays {
            guard let currentBrightness = display.getCurrentBrightness() else { continue }
            let brightnessValue = scale.next(from: currentBrightness, isUp: isUp)

            osd.show(value: brightnessValue, scale: scale)
            display.setBrightness(valueBrightness: brightnessValue)
        }
        return
    }
}
