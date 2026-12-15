import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid
import IOKit.hidsystem

@MainActor
final class ProbeAppDelegate: NSObject, NSApplicationDelegate {
    private struct EventBox: @unchecked Sendable {
        let owner: ProbeAppDelegate
        let event: CGEvent
    }

    private struct ValueBox: @unchecked Sendable {
        let owner: ProbeAppDelegate
        let value: IOHIDValue
    }

    private var textView: NSTextView!
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var hidManager: IOHIDManager?
    private var logHandle: FileHandle?
    private var lastHIDEntry: String?

    private let capturedKeyCodes: Set<Int64> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 106, 64, 79, 80, 90, 144, 145, 176, 178,
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        openLog()
        append("Нажимайте F1/F2, F5/F6, Mute и Volume −/+ на каждой клавиатуре.")
        append("Захватываются только функциональные и медиаклавиши; буквы и цифры игнорируются.")

        if !CGPreflightListenEventAccess() {
            append("Запрошен Input Monitoring. После выдачи разрешения перезапустите MediaKeyProbe.")
            CGRequestListenEventAccess()
        }
        installEventTap()
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            append("Запрошен доступ к исходным HID-событиям. После разрешения вернитесь в окно MediaKeyProbe.")
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        installHIDManager()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
        }
        if hidManager == nil {
            installHIDManager()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
            CFRunLoopSourceInvalidate(eventTapSource)
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
        }
        if let hidManager {
            IOHIDManagerClose(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        try? logHandle?.close()
    }

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Media Key Probe"
        window.center()

        let scrollView = NSScrollView(frame: window.contentView!.bounds)
        scrollView.autoresizingMask = [.width, .height]
        scrollView.hasVerticalScroller = true

        textView = NSTextView(frame: scrollView.bounds)
        textView.autoresizingMask = [.width, .height]
        textView.isEditable = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 12, height: 12)
        scrollView.documentView = textView
        window.contentView?.addSubview(scrollView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func openLog() {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("MediaKeyProbe.log")
        try? Data().write(to: url)
        logHandle = try? FileHandle(forWritingTo: url)
        logHandle?.seekToEndOfFile()
        append("Журнал: \(url.path)")
    }

    private func installEventTap() {
        let mask = CGEventMask(
            (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.keyUp.rawValue) |
                (1 << CGEventType.flagsChanged.rawValue) |
                (1 << UInt64(NSEvent.EventType.systemDefined.rawValue))
        )
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<ProbeAppDelegate>.fromOpaque(context).takeUnretainedValue()
            let box = EventBox(owner: owner, event: event)
            return MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = box.owner.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                        box.owner.append("CGEventTap был отключён системой и включён повторно.")
                    }
                } else {
                    box.owner.recordCGEvent(box.event, type: type)
                }
                return Unmanaged.passUnretained(box.event)
            }
        }

        eventTap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let eventTap else {
            append("CGEventTap недоступен: включите Input Monitoring для MediaKeyProbe и перезапустите приложение.")
            return
        }

        eventTapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
        append("CGEventTap запущен.")
    }

    private func installHIDManager() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let keyboard = [
            kIOHIDDeviceUsagePageKey: NSNumber(value: kHIDPage_GenericDesktop),
            kIOHIDDeviceUsageKey: NSNumber(value: kHIDUsage_GD_Keyboard),
        ]
        let consumer = [
            kIOHIDDeviceUsagePageKey: NSNumber(value: kHIDPage_Consumer),
            kIOHIDDeviceUsageKey: NSNumber(value: kHIDUsage_Csmr_ConsumerControl),
        ]
        let logitech = [kIOHIDVendorIDKey: NSNumber(value: 0x046D)]
        IOHIDManagerSetDeviceMatchingMultiple(manager, [keyboard, consumer, logitech] as CFArray)
        let callback: IOHIDValueCallback = { context, _, _, value in
            guard let context else { return }
            let owner = Unmanaged<ProbeAppDelegate>.fromOpaque(context).takeUnretainedValue()
            let box = ValueBox(owner: owner, value: value)
            MainActor.assumeIsolated {
                box.owner.recordHIDValue(box.value)
            }
        }
        IOHIDManagerRegisterInputValueCallback(manager, callback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            append("IOHIDManager недоступен (IOReturn \(result)); CGEventTap продолжит работу.")
            return
        }
        hidManager = manager
        append("IOHIDManager запущен.")
    }

    private func recordCGEvent(_ event: CGEvent, type: CGEventType) {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if type.rawValue == UInt32(NSEvent.EventType.systemDefined.rawValue), let nsEvent = NSEvent(cgEvent: event) {
            let data1 = nsEvent.data1
            append(String(
                format: "CG systemDefined device=%llu subtype=%d data1=0x%08llX media=%d state=0x%02X flags=0x%llX",
                UInt64(nsEvent.deviceID),
                nsEvent.subtype.rawValue,
                UInt64(bitPattern: Int64(data1)),
                (data1 & 0xFFFF0000) >> 16,
                (data1 & 0xFF00) >> 8,
                event.flags.rawValue
            ))
        } else if capturedKeyCodes.contains(keyCode) || (type == .flagsChanged && keyCode == 63) {
            let deviceID = NSEvent(cgEvent: event)?.deviceID ?? 0
            append(String(
                format: "CG %@ device=%llu keyCode=%lld flags=0x%llX",
                type == .keyDown ? "keyDown" : type == .keyUp ? "keyUp" : "flagsChanged",
                UInt64(deviceID),
                keyCode,
                event.flags.rawValue
            ))
        }
    }

    private func recordHIDValue(_ value: IOHIDValue) {
        let integer = IOHIDValueGetIntegerValue(value)
        let timestamp = IOHIDValueGetTimeStamp(value)
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        guard usage != 0xFFFFFFFF else { return }
        let captured = page == 12 || page == 0xFF || page >= 0xFF00 ||
            (page == 7 && (0x3A ... 0x73).contains(usage)) ||
            (page == 1 && usage == 0x9B)
        guard captured else { return }

        let device = IOHIDElementGetDevice(element)
        let product = IOHIDDeviceGetProperty(device, "Product" as CFString) as? String ?? "?"
        let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber ?? 0
        let productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber ?? 0
        let entry = String(
            format: "HID time=%llu %@ vendor=0x%04X product=0x%04X page=0x%04X usage=0x%04X cookie=%llu value=%lld",
            timestamp,
            product,
            vendor.uint32Value,
            productID.uint32Value,
            page,
            usage,
            UInt64(IOHIDElementGetCookie(element)),
            integer
        )
        guard entry != lastHIDEntry else { return }
        lastHIDEntry = entry
        append(entry)
    }

    private func append(_ line: String) {
        let output = "\(line)\n"
        textView?.string.append(output)
        textView?.scrollToEndOfDocument(nil)
        if let data = output.data(using: .utf8) {
            logHandle?.write(data)
        }
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = ProbeAppDelegate()
    application.delegate = delegate

    let menu = NSMenu()
    let menuItem = NSMenuItem()
    menuItem.submenu = NSMenu()
    menuItem.submenu?.addItem(withTitle: "Quit MediaKeyProbe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    menu.addItem(menuItem)
    application.mainMenu = menu
    application.setActivationPolicy(.regular)
    application.run()
}
