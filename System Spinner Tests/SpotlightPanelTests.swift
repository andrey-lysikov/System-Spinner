//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Testing
@testable import System_Spinner

@Suite("Spotlight panel placement")
struct SpotlightPanelPlacementTests {
    private let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private let secondary = NSRect(x: 1440, y: 0, width: 1920, height: 1080)

    @Test("Default frame is centered on the target visible screen")
    func defaultFrame() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let placed = SpotlightPanelPlacement.resolve(saved: [], panelHeight: 460, visible: visible, screens: [visible])
        #expect(placed.frame.width == SpotlightPanelPlacement.defaultWidth)
        #expect(placed.frame.height == 460)
        #expect(abs(placed.frame.midX - visible.midX) < 0.5)
        #expect(visible.contains(placed.frame))
    }

    @Test("Saved geometry round-trips position, width, and height")
    func savedGeometryRoundTrip() {
        let savedFrame = NSRect(x: 150, y: 180, width: 760, height: 530)
        let saved = SpotlightPanelPlacement.geometry(frame: savedFrame, maxHeight: 700, userHeight: 530)
        let placed = SpotlightPanelPlacement.resolve(saved: saved, panelHeight: 460, visible: primary, screens: [primary])
        #expect(placed.frame == savedFrame)
    }

    @Test("Disconnected screen falls back into an online screen")
    func disconnectedScreenFallback() {
        let savedFrame = NSRect(x: 3600, y: 200, width: 700, height: 500)
        let saved = SpotlightPanelPlacement.geometry(frame: savedFrame, maxHeight: 700, userHeight: 500)
        let placed = SpotlightPanelPlacement.resolve(saved: saved, panelHeight: 460, visible: primary, screens: [primary])
        #expect(primary.contains(placed.frame))
        #expect(placed.frame != savedFrame)
    }

    @Test("Partly visible saved frame is clamped to its visible screen")
    func partiallyOffscreenSavedFrame() {
        let savedFrame = NSRect(x: 900, y: 120, width: 700, height: 500)
        let saved = SpotlightPanelPlacement.geometry(frame: savedFrame, maxHeight: 700, userHeight: 500)
        let placed = SpotlightPanelPlacement.resolve(saved: saved, panelHeight: 460, visible: primary, screens: [primary, secondary])
        #expect(primary.contains(placed.frame))
        #expect(placed.frame.maxX <= primary.maxX)
    }

    @Test("Content grows upward without moving the input edge")
    func growsUpward() {
        let frame = NSRect(x: 100, y: 180, width: 680, height: 64)
        let fitted = SpotlightPanelPlacement.fittedFrame(
            frame: frame, contentHeight: 360, maxHeight: 480, screenTop: 900
        )
        #expect(fitted.minY == frame.minY)
        #expect(fitted.height == 360)
        #expect(fitted.maxY > frame.maxY)
    }

    @Test("Automatic results show up to four rows before scrolling")
    func automaticResultRows() {
        for count in [1, 2, 4] {
            let height = SpotlightPanelPlacement.automaticResultsHeight(
                contentHeight: CGFloat(count) * 50, itemCount: count, available: 500
            )
            #expect(height == CGFloat(count) * 50)
        }
        let scrolling = SpotlightPanelPlacement.automaticResultsHeight(
            contentHeight: 400, itemCount: 8, available: 500
        )
        #expect(scrolling == 200)
        let limited = SpotlightPanelPlacement.automaticResultsHeight(
            contentHeight: 400, itemCount: 8, available: 120
        )
        #expect(limited == 120)
    }

    @Test("Dimensions are clamped to the visible screen")
    func clampsToVisibleScreen() {
        let small = NSRect(x: 0, y: 0, width: 400, height: 220)
        let saved = [0.0, 0.0, 2000.0, 2000.0, 1.0, 2000.0]
        let placed = SpotlightPanelPlacement.resolve(saved: saved, panelHeight: 460, visible: small, screens: [small])
        #expect(placed.frame.width <= max(SpotlightPanelPlacement.minWidth, small.width))
        #expect(placed.frame.height <= max(SpotlightPanelPlacement.minHeight, small.height))
    }
}

@Suite("Spotlight panel window")
struct SpotlightPanelWindowTests {
    @Test("The real panel shows, hides, and releases its window")
    @MainActor
    func showHideAndStop() {
        let controller = SpotlightPanelController()
        controller.start()
        #expect(!controller.isVisible)
        #expect(controller.window?.isRestorable == false)
        controller.show()
        #expect(controller.isVisible)
        #expect(controller.window?.canBecomeKey == true)
        #expect(controller.window?.styleMask.contains(.resizable) == true)
        controller.hide()
        #expect(!controller.isVisible)
        controller.stop()
        #expect(controller.window == nil)
    }
}

@Suite("Spotlight panel selection")
struct SpotlightPanelSelectionTests {
    @Test("Selection moves by arrows and clamps at the list bounds")
    func movesAndClamps() {
        let ids = ["a", "b", "c"]
        #expect(SpotlightPanelPlacement.nextSelection(current: nil, delta: 1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: nil, delta: -1, ids: ids) == "c")
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: 1, ids: ids) == "b")
        #expect(SpotlightPanelPlacement.nextSelection(current: "b", delta: -1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: -1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: "c", delta: 1, ids: ids) == "c")
    }

    @Test("Selection handles empty lists and removed items")
    func resolvesRemovedSelection() {
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: 1, ids: []) == nil)
        #expect(SpotlightPanelPlacement.resolvedSelection(current: "b", ids: ["a", "b", "c"]) == "b")
        #expect(SpotlightPanelPlacement.resolvedSelection(current: "gone", ids: ["a", "b"]) == "a")
        #expect(SpotlightPanelPlacement.resolvedSelection(current: nil, ids: []) == nil)
    }
}


@Suite("Spotlight command visibility", .serialized)
struct SpotlightCommandVisibilityTests {
    @Test("Finished output is cleared on hide while a running command is retained")
    @MainActor
    func finishedOutputIsClearedOnHide() async throws {
        let preferences = Preferences.shared
        let previousCommands = preferences.spotlightCommandsEnabled
        let previousApplications = preferences.spotlightApplicationsEnabled
        preferences.spotlightCommandsEnabled = true
        preferences.spotlightApplicationsEnabled = false

        let index = SpotlightCommandIndex()
        let viewModel = SpotlightViewModel(commandIndex: index)
        defer {
            viewModel.cancelCurrentAction()
            viewModel.stop()
            preferences.spotlightCommandsEnabled = previousCommands
            preferences.spotlightApplicationsEnabled = previousApplications
        }

        index.refresh()
        for _ in 0..<100 {
            if index.match("echo hidden-output")?.mode == .inline, index.match("cat")?.mode == .inline { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        viewModel.input = "echo hidden-output"
        viewModel.performSelected()
        for _ in 0..<100 {
            if viewModel.commandRun?.isRunning == false { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let finished = try #require(viewModel.commandRun)
        #expect(!finished.isRunning)
        #expect(finished.output.contains("hidden-output"))

        viewModel.panelDidHide()
        #expect(viewModel.commandRun == nil)

        viewModel.input = "cat"
        viewModel.performSelected()
        #expect(viewModel.commandRun?.isRunning == true)
        viewModel.panelDidHide()
        #expect(viewModel.commandRun?.isRunning == true)
        #expect(viewModel.isInputLocked)
        viewModel.cancelCurrentAction()
        #expect(!viewModel.isInputLocked)
    }

    @Test("Starting a command prevents delayed search results from replacing its output")
    @MainActor
    func commandStartCancelsPendingSearch() async throws {
        let preferences = Preferences.shared
        let keys: [ReferenceWritableKeyPath<Preferences, Bool>] = [
            \.spotlightCommandsEnabled, \.spotlightApplicationsEnabled,
            \.spotlightFilesEnabled, \.spotlightContactsEnabled, \.spotlightCalendarEnabled,
            \.spotlightNotesEnabled, \.spotlightMailEnabled,
        ]
        let previous = keys.map { preferences[keyPath: $0] }
        for key in keys { preferences[keyPath: key] = false }
        preferences.spotlightCommandsEnabled = true

        let index = SpotlightCommandIndex()
        let viewModel = SpotlightViewModel(commandIndex: index)
        defer {
            viewModel.cancelCurrentAction()
            viewModel.stop()
            for (key, value) in zip(keys, previous) { preferences[keyPath: key] = value }
        }

        index.refresh()
        for _ in 0..<100 {
            if index.match("cat")?.mode == .inline { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        viewModel.input = "cat"
        viewModel.performSelected()
        #expect(viewModel.commandRun?.isRunning == true)

        try await Task.sleep(for: .milliseconds(700))
        #expect(viewModel.items.isEmpty)
        #expect(viewModel.selectedItem == nil)
        #expect(!viewModel.isSearching)
        #expect(viewModel.isInputLocked)
        viewModel.cancelCurrentAction()
        #expect(!viewModel.isInputLocked)
    }

    @Test("Mail Enter hides the panel before a slow open finishes")
    @MainActor
    func mailEnterHidesImmediately() async throws {
        let preferences = Preferences.shared
        let previousApplications = preferences.spotlightApplicationsEnabled
        let previousCommands = preferences.spotlightCommandsEnabled
        preferences.spotlightApplicationsEnabled = false
        preferences.spotlightCommandsEnabled = false
        let coordinator = SpotlightSearchCoordinator(
            sources: [OpenMailResultSource()], enabledSources: [.mail]
        )
        let viewModel = SpotlightViewModel(coordinator: coordinator)
        defer {
            viewModel.cancelCurrentAction()
            viewModel.stop()
            preferences.spotlightApplicationsEnabled = previousApplications
            preferences.spotlightCommandsEnabled = previousCommands
        }

        viewModel.input = "редькин"
        for _ in 0..<100 {
            if case .result? = viewModel.selectedItem { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard case .result? = viewModel.selectedItem else {
            Issue.record("Expected a selected mail result")
            return
        }

        var openedID: String?
        viewModel.mailOpenHandler = { id in
            openedID = id
            try await Task.sleep(for: .milliseconds(200))
            return true
        }
        var hideCount = 0
        viewModel.onRequestHide = { _ in hideCount += 1 }
        viewModel.performSelected()

        #expect(hideCount == 1)
        #expect(viewModel.input.isEmpty)
        #expect(viewModel.confirmedItem?.id == "result:message:123")
        for _ in 0..<100 {
            if openedID != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(openedID == "123")
    }
}


@Suite("Spotlight search activity")
struct SpotlightSearchActivityTests {
    @Test("Loading source recognizes notes and reminders across app languages")
    @MainActor
    func loadingSourceRecognition() {
        let notes = [
            "заметки про отчет", "notes about report", "Notizen Bericht", "notes rapport",
            "note rapporto", "ملاحظات التقرير", "メモ レポート", "笔记 报告",
        ]
        for query in notes {
            #expect(SpotlightViewModel.searchActivitySource(for: query) == .notes, "Input: \(query)")
        }
        let reminders = [
            "напоминания на завтра", "reminders for tomorrow", "Erinnerungen morgen", "rappels demain",
            "promemoria domani", "تذكيرات غدا", "明日のリマインダー", "明天的提醒",
        ]
        for query in reminders {
            #expect(SpotlightViewModel.searchActivitySource(for: query) == .reminders, "Input: \(query)")
        }
        #expect(SpotlightViewModel.searchActivitySource(for: "квартальный отчет") == nil)
    }

    @Test("Notes search shows only a localized loading card")
    @MainActor
    func notesLoadingCard() {
        let preferences = Preferences.shared
        let previousApplications = preferences.spotlightApplicationsEnabled
        let previousCommands = preferences.spotlightCommandsEnabled
        preferences.spotlightApplicationsEnabled = false
        preferences.spotlightCommandsEnabled = false
        let viewModel = SpotlightViewModel()
        defer {
            viewModel.cancelCurrentAction()
            viewModel.stop()
            preferences.spotlightApplicationsEnabled = previousApplications
            preferences.spotlightCommandsEnabled = previousCommands
        }

        viewModel.input = "заметки про отчет"
        guard case .intent(let card) = viewModel.items.first else {
            Issue.record("Expected a loading intent")
            return
        }
        #expect(viewModel.items.count == 1)
        #expect(card.isLoading)
        #expect(card.title == localizedString("Searching in Notes"))
        #expect(card.amount.isEmpty && card.result.isEmpty && card.detail.isEmpty)
        #expect(!viewModel.showsActivity)
    }
}


@MainActor
private final class OpenMailResultSource: SpotlightSearchSource {
    let source: SpotlightSource = .mail
    private let item = SpotlightResult(
        id: "123", kind: .message, title: "Mail subject",
        preview: .html("<p>Mail preview</p>")
    )

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        [item]
    }
}

@Suite("Spotlight web fallback")
struct SpotlightWebFallbackTests {
    @Test("Any general empty query can fall back to the browser")
    @MainActor
    func generalQueryFallback() {
        #expect(SpotlightViewModel.webSearchFallback(
            query: "трапизанол", localIntent: nil, enabled: true
        ) == "трапизанол")
        #expect(SpotlightViewModel.webSearchFallback(
            query: "Сколько у Сталлоне детей?", localIntent: nil, enabled: true
        ) == "Сколько у Сталлоне детей?")
        #expect(SpotlightViewModel.webSearchFallback(
            query: "трапизанол", localIntent: nil, enabled: false
        ) == nil)
        #expect(SpotlightViewModel.webSearchFallback(
            query: "отчёт", localIntent: .fileSearch("отчёт"), enabled: true
        ) == nil)
        #expect(SpotlightViewModel.webSearchFallback(
            query: "", localIntent: nil, enabled: true
        ) == nil)
        #expect(SpotlightViewModel.needsCoordinatorSearch(localIntent: nil))
        #expect(SpotlightViewModel.needsCoordinatorSearch(localIntent: .application("козлова")))
        #expect(!SpotlightViewModel.needsCoordinatorSearch(
            localIntent: .mailSearch(query: "козлова", date: nil, endDate: nil, countOnly: false, limit: 5)
        ))
        #expect(!SpotlightViewModel.needsCoordinatorSearch(
            localIntent: .calendarSearch(query: "козлова", date: nil, endDate: nil, countOnly: false)
        ))
    }
}
