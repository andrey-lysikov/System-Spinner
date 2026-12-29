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

    @Test("Frames are centered, restored and clamped to visible screens")
    func frames() {
        let visible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let centered = SpotlightPanelPlacement.resolve(saved: [], panelHeight: 460, visible: visible, screens: [visible])
        #expect(centered.frame.width == SpotlightPanelPlacement.defaultWidth)
        #expect(centered.frame.height == 460)
        #expect(abs(centered.frame.midX - visible.midX) < 0.5)
        #expect(visible.contains(centered.frame))

        let savedFrame = NSRect(x: 150, y: 180, width: 760, height: 530)
        let saved = SpotlightPanelPlacement.geometry(frame: savedFrame, maxHeight: 700, userHeight: 530)
        #expect(SpotlightPanelPlacement.resolve(saved: saved, panelHeight: 460, visible: primary, screens: [primary]).frame == savedFrame)

        let disconnectedFrame = NSRect(x: 3600, y: 200, width: 700, height: 500)
        let disconnectedSaved = SpotlightPanelPlacement.geometry(frame: disconnectedFrame, maxHeight: 700, userHeight: 500)
        let disconnected = SpotlightPanelPlacement.resolve(saved: disconnectedSaved, panelHeight: 460, visible: primary, screens: [primary])
        #expect(primary.contains(disconnected.frame))
        #expect(disconnected.frame != disconnectedFrame)

        let partialFrame = NSRect(x: 900, y: 120, width: 700, height: 500)
        let partialSaved = SpotlightPanelPlacement.geometry(frame: partialFrame, maxHeight: 700, userHeight: 500)
        let partial = SpotlightPanelPlacement.resolve(saved: partialSaved, panelHeight: 460, visible: primary, screens: [primary, secondary])
        #expect(primary.contains(partial.frame))
        #expect(partial.frame.maxX <= primary.maxX)

        let small = NSRect(x: 0, y: 0, width: 400, height: 220)
        let clamped = SpotlightPanelPlacement.resolve(saved: [0, 0, 2000, 2000, 1, 2000], panelHeight: 460, visible: small, screens: [small])
        #expect(clamped.frame.width <= max(SpotlightPanelPlacement.minWidth, small.width))
        #expect(clamped.frame.height <= max(SpotlightPanelPlacement.minHeight, small.height))
    }

    @Test("Content grows upward and scrolls after five rows")
    func contentSizing() {
        let frame = NSRect(x: 100, y: 180, width: 680, height: 64)
        let fitted = SpotlightPanelPlacement.fittedFrame(
            frame: frame, contentHeight: 360, maxHeight: 480, screenTop: 900
        )
        #expect(fitted.minY == frame.minY)
        #expect(fitted.height == 360)
        #expect(fitted.maxY > frame.maxY)

        for count in [1, 2, 4, 5] {
            let height = SpotlightPanelPlacement.automaticResultsHeight(
                contentHeight: CGFloat(count) * 50, itemCount: count, available: 500
            )
            #expect(height == CGFloat(count) * 50)
        }
        #expect(SpotlightPanelPlacement.automaticResultsHeight(contentHeight: 400, itemCount: 8, available: 500) == 250)
        #expect(SpotlightPanelPlacement.automaticResultsHeight(contentHeight: 400, itemCount: 8, available: 120) == 120)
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
    @Test("Selection moves, clamps and resolves removed items")
    func selection() {
        let ids = ["a", "b", "c"]
        #expect(SpotlightPanelPlacement.nextSelection(current: nil, delta: 1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: nil, delta: -1, ids: ids) == "c")
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: 1, ids: ids) == "b")
        #expect(SpotlightPanelPlacement.nextSelection(current: "b", delta: -1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: -1, ids: ids) == "a")
        #expect(SpotlightPanelPlacement.nextSelection(current: "c", delta: 1, ids: ids) == "c")
        #expect(SpotlightPanelPlacement.nextSelection(current: "a", delta: 1, ids: []) == nil)
        #expect(SpotlightPanelPlacement.resolvedSelection(current: "b", ids: ["a", "b", "c"]) == "b")
        #expect(SpotlightPanelPlacement.resolvedSelection(current: "gone", ids: ["a", "b"]) == "a")
        #expect(SpotlightPanelPlacement.resolvedSelection(current: nil, ids: []) == nil)
    }
}


@Suite("Spotlight panel shared state", .serialized)
struct SpotlightPanelSharedStateTests {
    @Suite("Spotlight command visibility")
    struct SpotlightCommandVisibilityTests {
        @Test("Finished output is cleared on hide while a running command is retained")
        @MainActor
        func finishedOutputIsClearedOnHide() async throws {
            let preferences = Preferences.shared
            let previousCommands = preferences.spotlightCommandsEnabled
            let previousApplications = preferences.spotlightApplicationsEnabled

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

            preferences.spotlightCommandsEnabled = true
            preferences.spotlightApplicationsEnabled = false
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

        @Test("Mail failure from a previous session does not reopen or overwrite new input")
        @MainActor
        func staleMailFailureDoesNotOverwriteNewSession() async throws {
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

            viewModel.mailOpenHandler = { _ in
                try await Task.sleep(for: .milliseconds(100))
                return false
            }
            var showCount = 0
            viewModel.onRequestHide = { [weak viewModel] _ in viewModel?.panelDidHide() }
            viewModel.onRequestShow = { showCount += 1 }
            viewModel.performSelected()

            #expect(viewModel.input.isEmpty)
            #expect(viewModel.items.isEmpty)

            viewModel.panelDidShow()
            viewModel.input = "2+2"
            #expect(!viewModel.items.isEmpty)

            try await Task.sleep(for: .milliseconds(200))
            #expect(showCount == 0)
            #expect(viewModel.statusMessage == nil)
            #expect(viewModel.input == "2+2")
            #expect(!viewModel.items.isEmpty)
        }
    }

    @Suite("Spotlight application launch")
    struct SpotlightApplicationLaunchTests {
        @Test("Asynchronous launch failure notifies without reopening the panel")
        @MainActor
        func launchFailureNotifies() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = true
            preferences.spotlightCommandsEnabled = false

            let application = SpotlightApplication(
                url: URL(fileURLWithPath: "/Applications/Failing.app"), name: "Failing"
            )
            let index = SpotlightApplicationIndex(applications: [application])
            let viewModel = SpotlightViewModel(applicationIndex: index)
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = application.name
            guard case .application? = viewModel.selectedItem else {
                Issue.record("Expected a selected application")
                return
            }

            var launchCompletion: (@MainActor @Sendable (Bool) -> Void)?
            var failedApplication: SpotlightApplication?
            var hideCount = 0
            var showCount = 0
            viewModel.applicationLaunchHandler = { _, completion in
                launchCompletion = completion
            }
            viewModel.applicationLaunchFailureHandler = { failedApplication = $0 }
            viewModel.onRequestHide = { _ in hideCount += 1 }
            viewModel.onRequestShow = { showCount += 1 }
            viewModel.performSelected()

            #expect(hideCount == 1)
            #expect(failedApplication == nil)
            let completion = try #require(launchCompletion)
            completion(false)

            #expect(failedApplication == application)
            #expect(showCount == 0)
            #expect(viewModel.statusMessage == nil)
        }

        @Test("Launch completion from a previous session preserves new input")
        @MainActor
        func staleLaunchCompletionPreservesNewSession() throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = true
            preferences.spotlightCommandsEnabled = false

            let application = SpotlightApplication(
                url: URL(fileURLWithPath: "/Applications/Previous.app"), name: "Previous"
            )
            let index = SpotlightApplicationIndex(applications: [application])
            let viewModel = SpotlightViewModel(applicationIndex: index)
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = application.name
            guard case .application? = viewModel.selectedItem else {
                Issue.record("Expected a selected application")
                return
            }

            var launchCompletion: (@MainActor @Sendable (Bool) -> Void)?
            viewModel.applicationLaunchHandler = { _, completion in
                launchCompletion = completion
            }
            viewModel.onRequestHide = { [weak viewModel] _ in viewModel?.panelDidHide() }
            viewModel.performSelected()

            #expect(viewModel.input.isEmpty)
            #expect(viewModel.items.isEmpty)

            viewModel.panelDidShow()
            viewModel.input = "2+2"
            #expect(!viewModel.items.isEmpty)

            let completion = try #require(launchCompletion)
            completion(true)

            #expect(viewModel.input == "2+2")
            #expect(!viewModel.items.isEmpty)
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

        @Test("Background search waits for its delay and runs off the main thread")
        @MainActor
        func delayedBackgroundSearch() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = false
            let source = PanelResultSource()
            let coordinator = SpotlightSearchCoordinator(sources: [source], enabledSources: [.files])
            let viewModel = SpotlightViewModel(
                coordinator: coordinator, backgroundSearchDelay: .milliseconds(30)
            )
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "report"
            #expect(source.calls.isEmpty)
            for _ in 0..<100 {
                if case .result? = viewModel.items.first { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(source.calls == ["report"])
            #expect(source.wasMainThread == false)
            #expect(viewModel.items.first?.id == "result:file:report")
        }

        @Test("Local intent skips spelling correction")
        @MainActor
        func localIntentSkipsSpellingCorrection() async {
            let viewModel = SpotlightViewModel()
            var correctionCalls = 0
            viewModel.textCorrectionHandler = { _ in
                correctionCalls += 1
                return "создай заметку Ошибка"
            }
            defer { viewModel.stop() }

            viewModel.input = "2+2"
            await Task.yield()
            #expect(correctionCalls == 0)
            guard case .intent(let card)? = viewModel.items.first else {
                Issue.record("Expected a calculation card")
                return
            }
            #expect(card.intent == .calculation(expression: "2+2", value: "4"))
        }

        @Test("Spelling correction produces a local note intent")
        @MainActor
        func spellingCorrectionProducesIntent() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = false
            let viewModel = SpotlightViewModel()
            viewModel.textCorrectionHandler = { _ in "создай заметку Купить молоко" }
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "создай замтеку Купить молоко"
            for _ in 0..<100 {
                if viewModel.items.first?.id == "intent-note" { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard case .intent(let card)? = viewModel.items.first else {
                Issue.record("Expected a corrected note card")
                return
            }
            #expect(card.intent == .note(title: "Купить молоко", text: ""))
            #expect(!viewModel.isSearching)
        }

        @Test("Unusable correction preserves the original search query")
        @MainActor
        func unusableCorrectionPreservesSearch() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = false
            let source = PanelResultSource()
            let viewModel = SpotlightViewModel(
                coordinator: SpotlightSearchCoordinator(sources: [source], enabledSources: [.files]),
                backgroundSearchDelay: .zero
            )
            viewModel.textCorrectionHandler = { _ in "completely different" }
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "report"
            for _ in 0..<100 {
                if source.calls == ["report"] { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(source.calls == ["report"])
        }

        @Test("Commands remain available while spelling correction is pending")
        @MainActor
        func commandsRemainAvailableDuringCorrection() {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = true
            let viewModel = SpotlightViewModel()
            viewModel.textCorrectionHandler = { input in
                try? await Task.sleep(for: .seconds(10))
                return input
            }
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "/bin/echo hello"
            guard case .command(let invocation)? = viewModel.items.first else {
                Issue.record("Expected an immediate command")
                return
            }
            #expect(invocation.input == "/bin/echo hello")
        }

        @Test("Stale spelling corrections are discarded")
        @MainActor
        func staleCorrectionsAreDiscarded() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = false
            let viewModel = SpotlightViewModel()
            viewModel.textCorrectionHandler = { input in
                try? await Task.sleep(for: .milliseconds(100))
                return input == "first" ? "создай заметку Устаревшая" : input
            }
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "first"
            viewModel.input = "2+2"
            try await Task.sleep(for: .milliseconds(150))
            #expect(!viewModel.items.contains { $0.id == "intent-note" })
            guard case .intent(let card)? = viewModel.items.first else {
                Issue.record("Expected the current calculation")
                return
            }
            #expect(card.intent == .calculation(expression: "2+2", value: "4"))
        }

        @Test("Fast application results merge with delayed source results")
        @MainActor
        func primaryResultsMergeWithBackgroundSearch() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            preferences.spotlightApplicationsEnabled = true
            preferences.spotlightCommandsEnabled = false
            let application = SpotlightApplication(
                url: URL(fileURLWithPath: "/Applications/Safari.app"), name: "Safari"
            )
            let source = PanelResultSource()
            let coordinator = SpotlightSearchCoordinator(sources: [source], enabledSources: [.files])
            let viewModel = SpotlightViewModel(
                applicationIndex: SpotlightApplicationIndex(applications: [application]),
                coordinator: coordinator, backgroundSearchDelay: .milliseconds(30)
            )
            defer {
                viewModel.stop()
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
            }

            viewModel.input = "Safari"
            #expect(viewModel.items.contains { $0.id == "application:/Applications/Safari.app" })
            for _ in 0..<150 {
                if viewModel.items.contains(where: { $0.id == "result:file:report" }), !viewModel.isSearching { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(source.calls == ["Safari"])
            #expect(viewModel.items.contains { $0.id == "result:file:report" })
            #expect(!viewModel.isSearching)
        }

        @Test("Reranking follows the first result until selection is explicit")
        @MainActor
        func rerankingSelection() async throws {
            let preferences = Preferences.shared
            let previousApplications = preferences.spotlightApplicationsEnabled
            let previousCommands = preferences.spotlightCommandsEnabled
            let previousWeb = preferences.spotlightWebSearchEnabled
            preferences.spotlightApplicationsEnabled = false
            preferences.spotlightCommandsEnabled = false
            preferences.spotlightWebSearchEnabled = false
            defer {
                preferences.spotlightApplicationsEnabled = previousApplications
                preferences.spotlightCommandsEnabled = previousCommands
                preferences.spotlightWebSearchEnabled = previousWeb
            }

            func run(explicitSelection: Bool) async throws -> String? {
                let file = StagedResultSource(
                    source: .files, delay: .milliseconds(20),
                    result: SpotlightResult(id: "weak", kind: .file, title: "Other")
                )
                let contact = StagedResultSource(
                    source: .contacts, delay: .milliseconds(100),
                    result: SpotlightResult(id: "exact", kind: .contact, title: "report")
                )
                let viewModel = SpotlightViewModel(
                    coordinator: SpotlightSearchCoordinator(
                        sources: [file, contact], enabledSources: [.files, .contacts]
                    ),
                    backgroundSearchDelay: .milliseconds(30)
                )
                defer { viewModel.stop() }
                viewModel.input = "report"
                for _ in 0..<150 {
                    if viewModel.items.contains(where: { $0.id == "result:file:weak" }) { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                if explicitSelection { viewModel.select(id: "result:file:weak") }
                for _ in 0..<150 {
                    if viewModel.items.count == 2, !viewModel.isSearching { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(viewModel.items.first?.id == "result:contact:exact")
                return viewModel.selectedID
            }

            #expect(try await run(explicitSelection: false) == "result:contact:exact")
            #expect(try await run(explicitSelection: true) == "result:file:weak")
        }

        @Test("Delayed results merge with current primary items without duplicates")
        @MainActor
        func delayedResultsMerge() {
            let application = SpotlightApplication(
                url: URL(fileURLWithPath: "/Applications/Safari.app"), name: "Safari"
            )
            let loading = SpotlightIntentCard(
                id: "intent-search-all", intent: .fileSearch("report"), title: "Searching",
                amount: "", result: "", detail: "", systemImage: "magnifyingglass", isLoading: true
            )
            let result = SpotlightResult(id: "report", kind: .file, title: "Report")
            let merged = SpotlightViewModel.mergedSearchItems(
                leadingItems: [], currentItems: [.intent(loading), .application(application)],
                results: [result, result], query: "report"
            )
            #expect(merged.map(\.id) == ["result:file:report", "application:/Applications/Safari.app"])

            let rekordbox = SpotlightApplication(
                url: URL(fileURLWithPath: "/Applications/rekordbox.app"), name: "rekordbox"
            )
            let file = SpotlightResult(id: "file", kind: .file, title: "андрей rekord")
            let event = SpotlightResult(id: "event", kind: .event, title: "посмотреть rekords")
            let weighted = SpotlightViewModel.mergedSearchItems(
                leadingItems: [.application(rekordbox)], currentItems: [], results: [event, file], query: "rekord"
            )
            #expect(weighted.map(\.id) == [
                "application:/Applications/rekordbox.app", "result:file:file", "result:event:event",
            ])

            let many = (0..<7).map { SpotlightResult(id: "\($0)", kind: .file, title: "Report \($0)") }
            let unlimited = SpotlightViewModel.mergedSearchItems(
                leadingItems: [], currentItems: [], results: many, query: "report"
            )
            #expect(unlimited.count == 7)
        }
    }

    @Test("Currency pipeline updates the card and copies its result")
    @MainActor
    func currencyPipelineCard() async throws {
        let preferences = Preferences.shared
        let previousApplications = preferences.spotlightApplicationsEnabled
        let previousCommands = preferences.spotlightCommandsEnabled
        preferences.spotlightApplicationsEnabled = false
        preferences.spotlightCommandsEnabled = false

        let viewModel = SpotlightViewModel()
        viewModel.rateTableHandler = {
            SpotlightRates.Table(date: "23.12.2026", rates: ["RUB": 1, "USD": 90])
        }
        defer {
            viewModel.stop()
            preferences.spotlightApplicationsEnabled = previousApplications
            preferences.spotlightCommandsEnabled = previousCommands
        }

        viewModel.input = "500$ - 15000 рублей"
        guard case .intent(let loadingCard)? = viewModel.items.first else {
            Issue.record("Expected a currency pipeline card")
            return
        }
        #expect(loadingCard.isLoading)
        #expect(loadingCard.amount == "500$ - 15000 рублей")

        var card: SpotlightIntentCard?
        for _ in 0..<100 {
            if case .intent(let current)? = viewModel.items.first, !current.isLoading {
                card = current
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let resultCard = try #require(card)
        #expect(resultCard.result.hasSuffix(" RUB"))
        #expect(resultCard.detail.contains("23.12.2026"))

        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal
        let resultText = resultCard.result.replacingOccurrences(of: " RUB", with: "")
        let result = try #require(formatter.number(from: resultText)?.doubleValue)
        #expect(abs(result - 30_000) < 0.000001)

        viewModel.performSelected()
        #expect(viewModel.copiedCardID == resultCard.id)
        #expect(NSPasteboard.general.string(forType: .string) == resultCard.copyValue)
    }

    @Test("Hidden panel resets the session after the delay and reopening cancels the timer")
    @MainActor
    func sessionResetAfterHide() async throws {
        let preferences = Preferences.shared
        let previousApplications = preferences.spotlightApplicationsEnabled
        let previousCommands = preferences.spotlightCommandsEnabled
        preferences.spotlightApplicationsEnabled = false
        preferences.spotlightCommandsEnabled = false

        let viewModel = SpotlightViewModel(sessionResetDelay: .seconds(2))
        defer {
            viewModel.stop()
            preferences.spotlightApplicationsEnabled = previousApplications
            preferences.spotlightCommandsEnabled = previousCommands
        }

        func enterQueryAndAwaitResult() async throws {
            viewModel.input = "2+2"
            for _ in 0..<100 where viewModel.items.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!viewModel.items.isEmpty)
        }

        try await enterQueryAndAwaitResult()

        viewModel.panelDidHide()
        try await Task.sleep(for: .milliseconds(2500))
        #expect(viewModel.input.isEmpty)
        #expect(viewModel.items.isEmpty)

        viewModel.panelDidShow()
        try await enterQueryAndAwaitResult()
        viewModel.panelDidHide()
        try await Task.sleep(for: .milliseconds(300))
        viewModel.panelDidShow()
        try await Task.sleep(for: .milliseconds(2500))
        #expect(!viewModel.items.isEmpty, "Reopening the panel must cancel the reset timer")
        viewModel.panelDidHide()
        try await Task.sleep(for: .milliseconds(2500))
        #expect(viewModel.input.isEmpty)
        #expect(viewModel.items.isEmpty)
    }
}


private final class PanelResultSource: SpotlightSearchSource, @unchecked Sendable {
    let source: SpotlightSource = .files
    private(set) var calls: [String] = []
    private(set) var wasMainThread: Bool?

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        wasMainThread = pthread_main_np() != 0
        calls.append(query)
        return [SpotlightResult(id: "report", kind: .file, title: "Report")]
    }
}


private final class StagedResultSource: SpotlightSearchSource, @unchecked Sendable {
    let source: SpotlightSource
    let delay: Duration
    let result: SpotlightResult

    init(source: SpotlightSource, delay: Duration, result: SpotlightResult) {
        self.source = source
        self.delay = delay
        self.result = result
    }

    func search(query: String, limit: Int) async throws -> [SpotlightResult] {
        try await Task.sleep(for: delay)
        return [result]
    }
}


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
    }
}
