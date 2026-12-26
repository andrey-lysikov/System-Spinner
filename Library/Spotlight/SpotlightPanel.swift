//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import QuickLookUI
import SwiftUI

struct SpotlightPanelPlacementResult: Equatable {
    let frame: NSRect
    let maxHeight: CGFloat
    let userHeight: CGFloat
}

enum SpotlightPanelPlacement {
    static let defaultWidth: CGFloat = 680
    static let defaultHeight: CGFloat = 64
    static let defaultMaxHeight: CGFloat = 480
    static let minWidth: CGFloat = 420
    static let minHeight: CGFloat = 64

    static func resolve(
        saved: [Double], panelHeight: CGFloat, visible: NSRect, screens: [NSRect]
    ) -> SpotlightPanelPlacementResult {
        let hasSaved = saved.count >= 4
        let maximumVisibleHeight = max(minHeight, visible.height)
        let width = hasSaved
            ? min(max(CGFloat(saved[2]), minWidth), max(minWidth, visible.width))
            : min(defaultWidth, max(minWidth, visible.width))
        let maxHeight = hasSaved
            ? min(max(CGFloat(saved[3]), minHeight), maximumVisibleHeight)
            : min(max(defaultMaxHeight, minHeight), maximumVisibleHeight)
        let savedHeight: CGFloat
        if saved.count >= 6, saved[5] > 0 {
            savedHeight = CGFloat(saved[5])
        } else {
            savedHeight = panelHeight
        }
        let height = min(max(savedHeight, minHeight), min(maxHeight, maximumVisibleHeight))

        func defaultFrame() -> NSRect {
            NSRect(
                x: visible.midX - width / 2,
                y: min(max(visible.minY, visible.minY + visible.height / 4), visible.maxY - height),
                width: width,
                height: height
            )
        }

        var frame = defaultFrame()
        if hasSaved {
            let remembered = NSRect(x: CGFloat(saved[0]), y: CGFloat(saved[1]), width: width, height: height)
            let targetScreens = screens.isEmpty ? [visible] : screens
            if targetScreens.contains(where: { $0.contains(remembered) }) {
                frame = remembered
            } else if let partial = targetScreens.first(where: {
                let overlap = $0.intersection(remembered)
                return !overlap.isEmpty && overlap.width >= width * 0.75
            }) {
                frame = NSRect(
                    x: min(max(remembered.minX, partial.minX), partial.maxX - width),
                    y: min(max(remembered.minY, partial.minY), partial.maxY - height),
                    width: width,
                    height: height
                )
            }
        }
        return SpotlightPanelPlacementResult(
            frame: frame,
            maxHeight: maxHeight,
            userHeight: saved.count >= 6 ? max(CGFloat(saved[5]), 0) : 0
        )
    }

    static func geometry(frame: NSRect, maxHeight: CGFloat, userHeight: CGFloat?) -> [Double] {
        [frame.minX, frame.minY, frame.width, maxHeight, 1, userHeight ?? 0]
    }

    static func automaticResultsHeight(contentHeight: CGFloat, itemCount: Int, available: CGFloat) -> CGFloat {
        guard contentHeight > 0, itemCount > 0 else { return 0 }
        let rowHeight = contentHeight / CGFloat(itemCount)
        return min(contentHeight, rowHeight * 4, available)
    }

    static func fittedFrame(
        frame: NSRect, contentHeight: CGFloat, maxHeight: CGFloat, screenTop: CGFloat
    ) -> NSRect {
        let limit = max(min(maxHeight, screenTop - frame.minY), minHeight)
        let natural = min(contentHeight.rounded(.up), limit)
        let height = max(natural, minHeight)
        guard abs(frame.height - height) >= 1 else { return frame }
        var result = frame
        result.size.height = height
        return result
    }

    static func nextSelection(current: String?, delta: Int, ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return delta >= 0 ? ids.first : ids.last
        }
        let next = (index + delta).clamped(to: 0...(ids.count - 1))
        return ids[next]
    }

    static func resolvedSelection(current: String?, ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        if let current, ids.contains(current) { return current }
        return ids.first
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

@MainActor
final class SpotlightWindow: NSPanel {
    var onEscape: () -> Void = {}
    var onSubmit: () -> Void = {}
    var onMoveSelection: (Int) -> Void = { _ in }
    var onSpace: () -> Bool = { false }
    var onRevealInFinder: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 13, flags == .command {  // Cmd+W
            onEscape()
            return true
        }
        if super.performKeyEquivalent(with: event) { return true }
        guard flags.subtracting(.shift) == .command else { return false }
        let action: Selector? =
            switch event.keyCode {
            case 0: #selector(NSText.selectAll(_:))
            case 8: #selector(NSText.copy(_:))
            case 9: #selector(NSText.paste(_:))
            case 7: #selector(NSText.cut(_:))
            case 6: flags.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: nil
            }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53:
            onEscape()
        case 126 where flags.isDisjoint(with: [.command, .option, .control]):
            onMoveSelection(-1)
        case 125 where flags.isDisjoint(with: [.command, .option, .control]):
            onMoveSelection(1)
        case 49 where flags.isDisjoint(with: [.command, .option, .control]):
            if !onSpace() { super.keyDown(with: event) }
        case 36 where flags.contains(.command), 76 where flags.contains(.command):
            onRevealInFinder()
        case 36 where !flags.contains(.shift), 76 where !flags.contains(.shift):
            onSubmit()
        default:
            super.keyDown(with: event)
        }
    }
}

@MainActor
final class SpotlightPanelController: NSObject, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = SpotlightPanelController()

    private(set) var window: SpotlightWindow?
    let viewModel: SpotlightViewModel

    private var isStarted = false
    private var screenObserver: Any?
    private var focusObserver: Any?
    private var quickLookFocusObserver: Any?
    private var maxPanelHeight: CGFloat = SpotlightPanelPlacement.defaultMaxHeight
    private var contentHeight: CGFloat = SpotlightPanelPlacement.minHeight
    private var fitScheduled = false
    private var actionHideTask: Task<Void, Never>?
    private var isApplyingFrame = false
    private var previousApplication: NSRunningApplication?
    private var temporaryPreviewDirectory: URL?
    private var previewItemURL: URL?
    private var previewItemObject: NSURL?

    override init() {
        viewModel = SpotlightViewModel()
        super.init()
        viewModel.onRequestHide = { [weak self] restoreFocus in
            self?.hideAfterConfirmation(restoreFocus: restoreFocus)
        }
        viewModel.onRequestShow = { [weak self] in
            self?.show()
        }
        viewModel.onTogglePreview = { [weak self] in
            self?.toggleQuickLook()
        }
        viewModel.onPreviewKey = { [weak self] in
            self?.handlePreviewKey() ?? false
        }
        viewModel.onEscape = { [weak self] in
            self?.handleEscape()
        }
        viewModel.onSelectionPreviewChanged = { [weak self] preview in
            self?.selectionPreviewDidChange(preview)
        }
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func start() {
        if !isStarted {
            isStarted = true
            if window == nil { makeWindow() }
            viewModel.start()
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screenParametersDidChange()
                }
            }
        } else if window == nil {
            makeWindow()
        }
    }

    func stop() {
        actionHideTask?.cancel()
        actionHideTask = nil
        closeQuickLook()
        removeFocusObserver()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let quickLookFocusObserver { NotificationCenter.default.removeObserver(quickLookFocusObserver) }
        quickLookFocusObserver = nil
        viewModel.stop()
        if let window {
            window.delegate = nil
            window.orderOut(nil)
            window.close()
        }
        window = nil
        isStarted = false
        cleanupTemporaryPreviews()
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        actionHideTask?.cancel()
        actionHideTask = nil
        start()
        guard let window else { return }
        previousApplication = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0
        }
        positionWindow()
        window.contentView?.layoutSubtreeIfNeeded()
        fit(contentHeight: contentHeight)
        window.animationBehavior = .none
        viewModel.panelDidShow()
        window.orderFrontRegardless()
        NSApp.activate()
        window.makeKey()
        installFocusObserver()
        installQuickLookFocusObserver()
    }

    func hide() {
        hide(restoreFocus: true)
    }

    private func hideAfterConfirmation(restoreFocus: Bool) {
        guard viewModel.confirmedItem != nil else {
            hide(restoreFocus: restoreFocus)
            return
        }
        actionHideTask?.cancel()
        actionHideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.hide(restoreFocus: restoreFocus)
        }
    }

    private func hide(restoreFocus: Bool) {
        actionHideTask?.cancel()
        actionHideTask = nil
        guard let window else { return }
        closeQuickLook()
        removeFocusObserver()
        window.orderOut(nil)
        viewModel.panelDidHide()
        if restoreFocus, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier {
            previousApplication?.activate()
        }
    }

    private func makeWindow() {
        let window = SpotlightWindow(
            contentRect: NSRect(x: 0, y: 0, width: SpotlightPanelPlacement.defaultWidth, height: SpotlightPanelPlacement.defaultHeight),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        window.delegate = self
        window.identifier = NSUserInterfaceItemIdentifier("customSpotlightPanel")
        window.setAccessibilityIdentifier("customSpotlightPanel")
        window.isRestorable = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isMovable = true
        window.isMovableByWindowBackground = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.minSize = NSSize(width: SpotlightPanelPlacement.minWidth, height: SpotlightPanelPlacement.minHeight)
        window.onEscape = { [weak self] in self?.handleEscape() }
        window.onSubmit = { [weak self] in self?.viewModel.performSelected() }
        window.onMoveSelection = { [weak self] delta in self?.viewModel.moveSelection(by: delta) }
        window.onSpace = { [weak self] in self?.handlePreviewKey() ?? false }
        window.onRevealInFinder = { [weak self] in self?.revealSelectedInFinder() }

        let root = SpotlightView(
            viewModel: viewModel,
            onHeightChange: { [weak self] height in self?.scheduleFit(contentHeight: height) }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        window.contentView = hosting
        self.window = window
        window.animationBehavior = .none
    }

    private func scheduleFit(contentHeight: CGFloat) {
        self.contentHeight = contentHeight
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fitScheduled = false
                self.fit(contentHeight: self.contentHeight)
            }
        }
    }

    private func fit(contentHeight: CGFloat) {
        self.contentHeight = contentHeight
        guard let window, !window.inLiveResize else { return }
        let screenTop = window.screen?.visibleFrame.maxY ?? .greatestFiniteMagnitude
        viewModel.heightLimit = max(
            min(maxPanelHeight, screenTop - window.frame.minY), SpotlightPanelPlacement.minHeight
        )
        let frame = SpotlightPanelPlacement.fittedFrame(
            frame: window.frame,
            contentHeight: contentHeight,
            maxHeight: maxPanelHeight,
            screenTop: screenTop
        )
        viewModel.panelHeight = frame.height
        guard frame != window.frame else { return }
        isApplyingFrame = true
        window.setFrame(frame, display: true)
        isApplyingFrame = false
    }

    private func positionWindow() {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        else { return }
        let visibleScreens = NSScreen.screens.map(\.visibleFrame)
        let currentHeight = window.frame.height > 0 ? window.frame.height : SpotlightPanelPlacement.defaultHeight
        let placed = SpotlightPanelPlacement.resolve(
            saved: Preferences.shared.customSpotlightPanelGeometry,
            panelHeight: currentHeight,
            visible: screen.visibleFrame,
            screens: visibleScreens
        )
        maxPanelHeight = placed.maxHeight
        isApplyingFrame = true
        window.setFrame(placed.frame, display: false)
        isApplyingFrame = false
        fit(contentHeight: contentHeight)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingFrame, window?.isVisible == true else { return }
        saveGeometry()
        fit(contentHeight: contentHeight)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, SpotlightPanelPlacement.minWidth), height: sender.frame.height)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveGeometry()
        fit(contentHeight: contentHeight)
    }

    func windowWillClose(_ notification: Notification) {
        closeQuickLook()
        viewModel.panelDidHide()
    }

    private func saveGeometry() {
        guard let window else { return }
        Preferences.shared.customSpotlightPanelGeometry = SpotlightPanelPlacement.geometry(
            frame: window.frame,
            maxHeight: maxPanelHeight,
            userHeight: nil
        )
    }

    private func screenParametersDidChange() {
        guard let window, window.isVisible else { return }
        let screens = NSScreen.screens.map(\.visibleFrame)
        if !screens.contains(where: { $0.intersects(window.frame) }) {
            positionWindow()
            saveGeometry()
        }
    }

    private func installFocusObserver() {
        removeFocusObserver()
        guard let window else { return }
        focusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.isVisible == true else { return }
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.window?.isVisible == true else { return }
                        if NSApp.keyWindow is QLPreviewPanel { return }
                        self.hide()
                    }
                }
            }
        }
    }

    private func installQuickLookFocusObserver() {
        guard quickLookFocusObserver == nil else { return }
        quickLookFocusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let isQuickLook = note.object is QLPreviewPanel
            MainActor.assumeIsolated {
                guard isQuickLook, let self, self.window?.isVisible == true else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.window?.isVisible == true, !(NSApp.keyWindow is QLPreviewPanel) else { return }
                        self.window?.makeKey()
                        self.viewModel.requestFocus()
                        if QLPreviewPanel.shared()?.isVisible != true {
                            self.previewItemURL = nil
                            self.previewItemObject = nil
                            self.cleanupTemporaryPreviews()
                        }
                    }
                }
            }
        }
    }

    private func removeFocusObserver() {
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        focusObserver = nil
        if let quickLookFocusObserver { NotificationCenter.default.removeObserver(quickLookFocusObserver) }
        quickLookFocusObserver = nil
    }

    // Quick Look

    private func handleEscape() {
        if QLPreviewPanel.shared()?.isVisible == true {
            closeQuickLook()
            refocusComposer()
            return
        }
        hide()
    }

    private func handlePreviewKey() -> Bool {
        if QLPreviewPanel.shared()?.isVisible == true {
            closeQuickLook()
            refocusComposer()
            return true
        }
        guard viewModel.hasExplicitSelection, viewModel.selectedPreview != nil else { return false }
        openQuickLook()
        return true
    }

    private func toggleQuickLook() {
        if QLPreviewPanel.shared()?.isVisible == true {
            closeQuickLook()
            refocusComposer()
        } else {
            openQuickLook()
        }
    }

    private func openQuickLook() {
        guard let preview = viewModel.selectedPreview, let url = makePreviewURL(for: preview) else { return }
        previewItemURL = url
        previewItemObject = url as NSURL
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.orderFrontRegardless()
    }

    private func closeQuickLook() {
        let panel = QLPreviewPanel.shared()
        if panel?.isVisible == true {
            panel?.close()
            panel?.orderOut(nil)
        }
        panel?.dataSource = nil
        panel?.delegate = nil
        previewItemURL = nil
        previewItemObject = nil
        cleanupTemporaryPreviews()
    }

    private func selectionPreviewDidChange(_ preview: SpotlightPreview?) {
        let panel = QLPreviewPanel.shared()
        guard panel?.isVisible == true else { return }
        guard let preview, let url = makePreviewURL(for: preview) else {
            closeQuickLook()
            return
        }
        previewItemURL = url
        previewItemObject = url as NSURL
        panel?.reloadData()
    }

    private func makePreviewURL(for preview: SpotlightPreview) -> URL? {
        switch preview {
        case .file(let url):
            return url
        case .html(let content):
            return writeTemporaryPreview(content, extension: "html")
        case .text(let content):
            return writeTemporaryPreview(content, extension: "txt")
        case .vCard(let content):
            return writeTemporaryPreview(content, extension: "vcf")
        case .calendar(let content):
            return writeTemporaryPreview(content, extension: "ics")
        }
    }

    private func writeTemporaryPreview(_ content: String, extension pathExtension: String) -> URL? {
        let manager = FileManager.default
        let directory: URL
        if let temporaryPreviewDirectory {
            directory = temporaryPreviewDirectory
        } else {
            directory = manager.temporaryDirectory.appendingPathComponent(
                "SystemSpinnerSpotlight-\(UUID().uuidString)", isDirectory: true)
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                return nil
            }
            temporaryPreviewDirectory = directory
        }
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(pathExtension)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private func cleanupTemporaryPreviews() {
        guard let directory = temporaryPreviewDirectory else { return }
        temporaryPreviewDirectory = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func refocusComposer() {
        window?.makeKey()
        viewModel.requestFocus()
    }

    private func revealSelectedInFinder() {
        viewModel.performSelected(revealInFinder: true)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewItemObject == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { previewItemObject }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        false
    }
}
