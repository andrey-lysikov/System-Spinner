//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Cocoa
@preconcurrency import UserNotifications

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItemController = StatusItemController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        terminateOtherInstances()

        UNUserNotificationCenter.current().delegate = self
        statusItemController.start()
        SpotlightPermissions.requestEnabled()
        if Preferences.shared.usesCustomSpotlight {
            SpotlightPanelController.shared.start()
            KeyboardController.shared.startSpotlightHotkey()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        KeyboardController.shared.retrySpotlightHotkey()
    }

    func applicationWillTerminate(_ notification: Notification) {
        KeyboardController.shared.stopSpotlightHotkey()
        SpotlightPanelController.shared.stop()
        KeyboardController.shared.stop()
        statusItemController.stop()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    private func terminateOtherInstances() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }

        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        where app.processIdentifier != NSRunningApplication.current.processIdentifier {
            app.terminate()
        }
    }
}

extension AppDelegate: @preconcurrency UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        switch NotificationAction(rawValue: response.actionIdentifier) {
        case .download:
            NSWorkspace.shared.open(UpdateChecker.latestReleaseURL)
        case .openKeyboardShortcuts:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
        case nil:
            break
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

enum NotificationAction: String, CaseIterable {
    case download = "action.download"
    case openKeyboardShortcuts = "action.openKeyboardShortcuts"

    var title: String {
        switch self {
        case .download: return localizedString("Download")
        case .openKeyboardShortcuts: return localizedString("Open Keyboard Settings")
        }
    }
}

final class NotificationService: Sendable {
    static let shared = NotificationService()

    private init() {}

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func send(title: String, body: String = "", action: NotificationAction? = nil) {
        let center = UNUserNotificationCenter.current()
        Task {
            let settings = await center.notificationSettings()
            guard [.authorized, .provisional].contains(settings.authorizationStatus) else { return }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let categories = NotificationAction.allCases.map { action in
                let button = UNNotificationAction(identifier: action.rawValue, title: action.title, options: [])
                return UNNotificationCategory(identifier: "ACTION.\(action.rawValue)",
                                              actions: [button],
                                              intentIdentifiers: [],
                                              hiddenPreviewsBodyPlaceholder: "",
                                              options: .customDismissAction)
            }
            center.setNotificationCategories(Set(categories))
            if let action {
                content.categoryIdentifier = "ACTION.\(action.rawValue)"
            }

            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
