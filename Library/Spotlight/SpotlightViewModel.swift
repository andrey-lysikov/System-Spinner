//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import Foundation
import Observation
import UserNotifications

struct SpotlightIntentCard: Identifiable {
    let id: String
    let intent: SpotlightIntent
    var title: String
    var amount: String
    var result: String
    var detail: String
    var systemImage: String
    var isLoading: Bool = false
    var copyValue: String?
}

enum SpotlightPanelItem: Identifiable {
    case application(SpotlightApplication)
    case command(SpotlightCommandInvocation)
    case intent(SpotlightIntentCard)
    case result(SpotlightResult)

    var id: String {
        switch self {
        case .application(let app): "application:\(app.url.path)"
        case .command(let invocation): "command:\(invocation.input)"
        case .intent(let card): card.id
        case .result(let result): "result:\(result.kind.rawValue):\(result.id)"
        }
    }

    var preview: SpotlightPreview? {
        if case .result(let result) = self { return result.preview }
        return nil
    }
}

@MainActor
@Observable
final class SpotlightViewModel {
    private struct ActionToken {
        let session: UInt64
        let input: UInt64
    }

    let applicationIndex: SpotlightApplicationIndex
    let commandIndex: SpotlightCommandIndex
    @ObservationIgnored private let coordinator: SpotlightSearchCoordinator
    @ObservationIgnored private let preferences = Preferences.shared
    @ObservationIgnored private let backgroundSearchDelay: Duration
    @ObservationIgnored private let sessionResetDelay: Duration

    var input = "" {
        didSet {
            guard input != oldValue else { return }
            inputDidChange()
        }
    }
    private(set) var items: [SpotlightPanelItem] = []
    private(set) var selectedID: String?
    private(set) var hasExplicitSelection = false
    var completion = ""
    private(set) var focusToken = 0
    private(set) var isSearching = false
    var heightLimit: CGFloat = SpotlightPanelPlacement.defaultMaxHeight
    var panelHeight: CGFloat = 0
    private(set) var searchErrors: [String] = []
    private(set) var statusMessage: String?
    private(set) var statusIsError = false
    private(set) var copiedCardID: String?
    private(set) var confirmedItem: SpotlightPanelItem?
    private(set) var commandRun: SpotlightCommandRun?

    @ObservationIgnored var onRequestHide: ((Bool) -> Void)?
    @ObservationIgnored var onRequestShow: (() -> Void)?
    @ObservationIgnored var onTogglePreview: (() -> Void)?
    @ObservationIgnored var onPreviewKey: (() -> Bool)?
    @ObservationIgnored var onEscape: (() -> Void)?
    @ObservationIgnored var onSelectionPreviewChanged: ((SpotlightPreview?) -> Void)?
    @ObservationIgnored var textCorrectionHandler: (String) async -> String = {
        await SpotlightTextCorrector.correct($0)
    }
    @ObservationIgnored var rateTableHandler: (() async -> SpotlightRates.Table?)?
    @ObservationIgnored var mailOpenHandler: (String) async throws -> Bool = { id in
        try await SpotlightMailSource.openMessage(id: id)
    }
    @ObservationIgnored var applicationLaunchHandler: (
        (SpotlightApplication, @escaping @MainActor @Sendable (Bool) -> Void) -> Void
    )?
    @ObservationIgnored var applicationLaunchFailureHandler: (SpotlightApplication) -> Void = { application in
        NotificationService.shared.send(
            title: localizedString("The application could not be opened."), body: application.name
        )
    }

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var rateTask: Task<Void, Never>?
    @ObservationIgnored private var weatherTask: Task<Void, Never>?
    @ObservationIgnored private var webTask: Task<Void, Never>?
    @ObservationIgnored private var personalTask: Task<Void, Never>?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?
    @ObservationIgnored private var confirmationTask: Task<Void, Never>?
    @ObservationIgnored private var actionTask: Task<Void, Never>?
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var sessionGeneration: UInt64 = 0
    @ObservationIgnored private var inputGeneration: UInt64 = 0
    @ObservationIgnored private var completionReplacement: String?
    @ObservationIgnored private var actionInFlight = false
    @ObservationIgnored private var acceptsBackgroundResults = false
    @ObservationIgnored private var instantActionLocked = false
    @ObservationIgnored private var lastCompletedCreationKey: String?
    @ObservationIgnored private var commandProcess: SpotlightCommandProcess?
    @ObservationIgnored private var commandSanitizer = SpotlightOutputSanitizer()
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var sessionResetTask: Task<Void, Never>?
    @ObservationIgnored private var clearsSessionOnHide = false

    init(
        applicationIndex: SpotlightApplicationIndex = SpotlightApplicationIndex(),
        commandIndex: SpotlightCommandIndex = SpotlightCommandIndex(),
        coordinator: SpotlightSearchCoordinator = SpotlightSearchCoordinator(),
        backgroundSearchDelay: Duration = .seconds(1),
        sessionResetDelay: Duration = .seconds(600)
    ) {
        self.applicationIndex = applicationIndex
        self.commandIndex = commandIndex
        self.coordinator = coordinator
        self.backgroundSearchDelay = backgroundSearchDelay
        self.sessionResetDelay = sessionResetDelay
    }

    isolated deinit {
        searchTask?.cancel()
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        feedbackTask?.cancel()
        commandProcess?.terminate()
    }

    var selectedItem: SpotlightPanelItem? {
        guard let selectedID else { return nil }
        return items.first(where: { $0.id == selectedID })
    }

    var selectedPreview: SpotlightPreview? { selectedItem?.preview }
    var errorMessage: String? {
        var messages = searchErrors
        if statusIsError, let statusMessage, !messages.contains(statusMessage) {
            messages.append(statusMessage)
        }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    var showsActivity: Bool {
        if actionInFlight { return confirmedItem == nil }
        guard isSearching else { return false }
        return !items.contains { item in
            if case .intent(let card) = item { return card.isLoading }
            return false
        }
    }
    var isInputLocked: Bool { commandRun?.isRunning == true }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        if preferences.spotlightApplicationsEnabled { applicationIndex.refresh() }
        if preferences.spotlightCommandsEnabled { commandIndex.refresh() }
    }

    func stop() {
        searchTask?.cancel()
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        feedbackTask?.cancel()
        confirmationTask?.cancel()
        actionTask?.cancel()
        sessionResetTask?.cancel()
        sessionResetTask = nil
        searchTask = nil
        rateTask = nil
        weatherTask = nil
        webTask = nil
        personalTask = nil
        feedbackTask = nil
        confirmationTask = nil
        confirmedItem = nil
        actionTask = nil
        actionInFlight = false
        instantActionLocked = false
        clearsSessionOnHide = false
        generation &+= 1
        sessionGeneration &+= 1
        inputGeneration &+= 1
        commandProcess?.terminate()
        commandProcess = nil
        commandRun = nil
        items = []
        selectedID = nil
        hasExplicitSelection = false
        onSelectionPreviewChanged?(nil)
        input = ""
        acceptsBackgroundResults = false
        isStarted = false
    }

    func panelDidShow() {
        sessionGeneration &+= 1
        clearsSessionOnHide = false
        sessionResetTask?.cancel()
        sessionResetTask = nil
        start()
        statusMessage = nil
        statusIsError = false
        if preferences.spotlightApplicationsEnabled, applicationIndex.applications.isEmpty {
            applicationIndex.refresh()
        }
        if preferences.spotlightCommandsEnabled, commandIndex.searchPath.isEmpty {
            commandIndex.refresh()
        }
        focusToken += 1
        inputDidChange()
    }

    func panelDidHide() {
        searchTask?.cancel()
        searchTask = nil
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        rateTask = nil
        generation &+= 1
        acceptsBackgroundResults = false
        isSearching = false
        confirmationTask?.cancel()
        confirmationTask = nil
        confirmedItem = nil
        panelHeight = 0
        if commandRun?.isRunning == false {
            commandRun = nil
            commandProcess = nil
        }
        if clearsSessionOnHide {
            clearsSessionOnHide = false
            sessionResetTask?.cancel()
            sessionResetTask = nil
            resetSession()
        } else {
            scheduleSessionReset(after: sessionResetDelay)
        }
    }

    private func scheduleSessionReset(after delay: Duration) {
        sessionResetTask?.cancel()
        sessionResetTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.sessionResetTask = nil
            self.resetSession()
        }
    }

    private func resetSession() {
        confirmationTask?.cancel()
        confirmationTask = nil
        confirmedItem = nil
        if commandRun?.isRunning == false {
            commandRun = nil
            commandProcess = nil
        }
        if input.isEmpty {
            inputDidChange()
        } else {
            input = ""
        }
    }

    func requestFocus() {
        focusToken += 1
    }

    func requestClose() {
        onEscape?()
    }

    func handlePreviewKey() -> Bool {
        onPreviewKey?() ?? false
    }

    func togglePreview() {
        onTogglePreview?()
    }

    func select(id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        hasExplicitSelection = true
        selectedID = id
        onSelectionPreviewChanged?(selectedPreview)
    }

    func moveSelection(by delta: Int) {
        let next = SpotlightPanelPlacement.nextSelection(current: selectedID, delta: delta, ids: items.map(\.id))
        hasExplicitSelection = true
        guard next != selectedID || selectedID == nil else { return }
        selectedID = next
        onSelectionPreviewChanged?(selectedPreview)
    }

    func acceptCompletion() {
        guard !completion.isEmpty else { return }
        let replacement = completionReplacement ?? input + completion
        completion = ""
        completionReplacement = nil
        input = replacement
    }

    private func updateItems(_ newItems: [SpotlightPanelItem]) {
        items = newItems
        let ids = newItems.map(\.id)
        selectedID = hasExplicitSelection
            ? SpotlightPanelPlacement.resolvedSelection(current: selectedID, ids: ids)
            : ids.first
        onSelectionPreviewChanged?(selectedPreview)
    }

    private func inputDidChange() {
        searchTask?.cancel()
        searchTask = nil
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        rateTask = nil
        feedbackTask?.cancel()
        feedbackTask = nil
        generation &+= 1
        inputGeneration &+= 1
        acceptsBackgroundResults = true
        hasExplicitSelection = false
        completion = ""
        completionReplacement = nil
        searchErrors = []
        statusMessage = nil
        statusIsError = false
        copiedCardID = nil
        if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            confirmationTask?.cancel()
            confirmedItem = nil
        }
        isSearching = false
        lastCompletedCreationKey = nil

        if commandRun?.isRunning == true {
            updateItems([])
            return
        }

        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            updateItems([])
            return
        }

        let features = interpreterFeatures()
        let intent = SpotlightInterpreter.interpret(query, features: features)
        let webFallback = Self.webSearchFallback(
            query: query, localIntent: intent, enabled: features.webSearch
        )
        if handleIntent(intent, webFallback: webFallback) { return }
        if intent == nil {
            startCorrectedInput(query: query, webFallback: webFallback)
            return
        }
        startRegularSearch(query: query, webFallback: webFallback)
    }

    private func handleIntent(
        _ intent: SpotlightIntent?, webFallback: String?
    ) -> Bool {
        guard let intent else { return false }
        switch intent {
        case .application(let applicationQuery):
            guard preferences.spotlightApplicationsEnabled else { return false }
            let matches = applicationMatches(for: applicationQuery, limit: 5)
            guard !matches.isEmpty else { return false }
            updateCompletion(for: matches[0], query: applicationQuery)
            startSearch(
                query: applicationQuery, leadingItems: matches.map { .application($0) },
                webFallback: webFallback
            )
            return true
        case .fileSearch(let fileQuery):
            startSearch(query: fileQuery, leadingItems: [], source: .files)
            return true
        default:
            guard let card = makeIntentCard(for: intent) else { return false }
            updateItems([.intent(card)])
            if !startAsyncIntent(intent, cardID: card.id) {
                isSearching = false
            }
            return true
        }
    }

    private func regularLeadingItems(for query: String) -> [SpotlightPanelItem] {
        let command: SpotlightCommandInvocation? = preferences.spotlightCommandsEnabled ? commandIndex.match(query) : nil
        var leading: [SpotlightPanelItem] = []
        if let command { leading.append(.command(command)) }
        if preferences.spotlightApplicationsEnabled {
            let matches = applicationMatches(for: query, limit: 5)
            if let best = matches.first, command == nil {
                updateCompletion(for: best, query: query)
            }
            leading.append(contentsOf: matches.map { .application($0) })
        }
        return leading
    }

    private func startRegularSearch(query: String, webFallback: String?) {
        startSearch(
            query: query, leadingItems: regularLeadingItems(for: query), webFallback: webFallback
        )
    }

    private func startCorrectedInput(query: String, webFallback: String?) {
        let leading = regularLeadingItems(for: query)
        updateItems(
            leading.isEmpty ? [.intent(Self.makeSearchActivityCard(for: query, source: nil))] : leading
        )
        isSearching = true
        let token = generation
        searchTask = Task { [weak self] in
            guard let self else { return }
            let corrected = await self.textCorrectionHandler(query)
            guard !Task.isCancelled, self.generation == token else { return }
            if corrected != query {
                let correctedIntent = SpotlightInterpreter.interpret(
                    corrected, features: self.interpreterFeatures()
                )
                if self.handleIntent(correctedIntent, webFallback: webFallback) { return }
            }
            self.startRegularSearch(query: query, webFallback: webFallback)
        }
    }

    private func interpreterFeatures() -> SpotlightInterpreter.Features {
        var features = SpotlightInterpreter.Features()
        features.applications = preferences.spotlightApplicationsEnabled
        features.calculator = preferences.spotlightCalculatorEnabled
        features.converters = preferences.spotlightConvertersEnabled
        features.time = preferences.spotlightTimeEnabled
        features.weather = preferences.spotlightWeatherEnabled
        features.webSearch = preferences.spotlightWebSearchEnabled
        features.files = preferences.spotlightFilesEnabled
        features.actions = preferences.spotlightActionsEnabled
        features.mail = preferences.spotlightMailEnabled
        features.calendar = preferences.spotlightCalendarEnabled
        return features
    }

    static func webSearchFallback(query: String, localIntent: SpotlightIntent?, enabled: Bool) -> String? {
        guard enabled, !query.isEmpty else { return nil }
        if case .fileSearch? = localIntent { return nil }
        return query
    }

    private func applicationMatches(for query: String, limit: Int) -> [SpotlightApplication] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [SpotlightApplication] = []
        var seen = Set<String>()
        if let best = applicationIndex.match(trimmed)?.application {
            result.append(best)
            seen.insert(best.url.path)
        }
        let forms = SpotlightLanguageParser.queryForms(trimmed).map { fold($0) }
        let candidates = applicationIndex.applications.filter { app in
            let name = SpotlightLanguageParser.foldedSearchText(app.name)
            return !seen.contains(app.url.path) && forms.contains(where: { name.contains($0) })
        }.sorted { lhs, rhs in
            let left = SpotlightLanguageParser.foldedSearchText(lhs.name)
            let right = SpotlightLanguageParser.foldedSearchText(rhs.name)
            let l = forms.contains(where: { left.hasPrefix($0) })
            let r = forms.contains(where: { right.hasPrefix($0) })
            return l != r ? l : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        for app in candidates where result.count < limit {
            result.append(app)
            seen.insert(app.url.path)
        }
        return result
    }

    private func updateCompletion(for app: SpotlightApplication, query: String) {
        let foldedName = fold(app.name)
        let foldedQuery = fold(query)
        guard foldedName.hasPrefix(foldedQuery), app.name.count >= query.count else { return }
        let suffix = String(app.name.dropFirst(query.count))
        guard !suffix.isEmpty else { return }
        completion = suffix
        completionReplacement = app.name
    }

    private func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "ё", with: "е").lowercased()
    }

    static func searchActivitySource(for query: String) -> SpotlightSource? {
        SpotlightLanguageParser.searchRequest(query).primarySource
    }

    private static func makeSearchActivityCard(
        for query: String, source explicitSource: SpotlightSource?
    ) -> SpotlightIntentCard {
        let source = explicitSource ?? searchActivitySource(for: query)
        let title: String
        let systemImage: String
        switch source {
        case .files:
            title = localizedString("Searching in Files")
            systemImage = "doc"
        case .notes:
            title = localizedString("Searching in Notes")
            systemImage = "note.text"
        case .reminders:
            title = localizedString("Searching in Reminders")
            systemImage = "checklist"
        case .calendar:
            title = localizedString("Searching in Calendar")
            systemImage = "calendar"
        case .mail:
            title = localizedString("Searching in Mail")
            systemImage = "envelope"
        case .contacts, nil:
            title = localizedString("Searching")
            systemImage = "magnifyingglass"
        }
        return SpotlightIntentCard(
            id: "intent-search-\(source?.rawValue ?? "all")", intent: .fileSearch(query),
            title: title, amount: "", result: "", detail: "",
            systemImage: systemImage, isLoading: true
        )
    }

    private func searchBatchAfterDelay(
        query: String, token: UInt64, delay: Duration,
        onUpdate: @escaping (SpotlightSearchBatch) -> Void = { _ in }
    ) async -> SpotlightSearchBatch {
        guard !query.isEmpty else { return SpotlightSearchBatch() }
        do {
            try await Task.sleep(for: delay)
        } catch {
            return SpotlightSearchBatch()
        }
        guard !Task.isCancelled, generation == token else { return SpotlightSearchBatch() }
        return await coordinator.search(query: query, onUpdate: onUpdate)
    }

    private func startSearch(
        query: String, leadingItems: [SpotlightPanelItem], webFallback: String? = nil,
        source: SpotlightSource? = nil
    ) {
        updateItems(
            leadingItems.isEmpty
                ? [.intent(Self.makeSearchActivityCard(for: query, source: source))]
                : leadingItems
        )
        isSearching = true
        let token = generation
        searchTask = Task { [weak self] in
            guard let self else { return }
            let batch = await self.searchBatchAfterDelay(
                query: query, token: token, delay: self.backgroundSearchDelay,
                onUpdate: { batch in
                    guard self.generation == token, self.acceptsBackgroundResults, !batch.results.isEmpty else { return }
                    self.applySearchBatch(
                        query: query, leadingItems: leadingItems, batch: batch, finishesSearch: false
                    )
                }
            )
            guard !Task.isCancelled, self.generation == token else { return }
            await self.performSearch(
                query: query, leadingItems: leadingItems, webFallback: webFallback, batch: batch
            )
        }
    }

    static let fastLayerBonus = 1000

    static func mergedSearchItems(
        leadingItems: [SpotlightPanelItem], currentItems: [SpotlightPanelItem], results: [SpotlightResult],
        query: String
    ) -> [SpotlightPanelItem] {
        func score(_ item: SpotlightPanelItem) -> Int {
            switch item {
            case .application(let app):
                SpotlightRelevance.score(title: app.name, query: query) + fastLayerBonus
            case .command(let invocation):
                SpotlightRelevance.score(title: invocation.input, query: query) + fastLayerBonus
            case .intent(let card):
                SpotlightRelevance.score(title: card.title, subtitle: card.result, detail: card.detail, query: query)
            case .result(let result):
                SpotlightRelevance.score(
                    title: result.title, subtitle: result.subtitle, detail: result.detail, query: query
                )
            }
        }
        func priority(_ item: SpotlightPanelItem) -> Int {
            switch item {
            case .command: 0
            case .application: 1
            case .intent: SpotlightSearchCoordinator.kindOrder.count + 2
            case .result(let result):
                (SpotlightSearchCoordinator.kindOrder.firstIndex(of: result.kind) ?? SpotlightSearchCoordinator.kindOrder.count) + 2
            }
        }
        func title(_ item: SpotlightPanelItem) -> String {
            switch item {
            case .application(let app): app.name
            case .command(let invocation): invocation.input
            case .intent(let card): card.title
            case .result(let result): result.title
            }
        }

        let primary = currentItems.filter { item in
            if case .intent(let card) = item, card.id.hasPrefix("intent-search-") { return false }
            return true
        }
        var seen = Set<String>()
        let unique = (leadingItems + primary + results.map(SpotlightPanelItem.result)).filter { item in
            seen.insert(item.id).inserted
        }
        return unique.enumerated().sorted { lhs, rhs in
            let leftScore = score(lhs.element)
            let rightScore = score(rhs.element)
            if leftScore != rightScore { return leftScore > rightScore }
            let leftPriority = priority(lhs.element)
            let rightPriority = priority(rhs.element)
            if leftPriority != rightPriority { return leftPriority < rightPriority }
            let leftDate: Date
            let rightDate: Date
            if case .result(let result) = lhs.element { leftDate = result.date ?? .distantPast } else { leftDate = .distantPast }
            if case .result(let result) = rhs.element { rightDate = result.date ?? .distantPast } else { rightDate = .distantPast }
            if leftDate != rightDate { return leftDate > rightDate }
            let titleOrder = title(lhs.element).localizedStandardCompare(title(rhs.element))
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func performSearch(
        query: String, leadingItems: [SpotlightPanelItem], webFallback: String? = nil,
        batch: SpotlightSearchBatch? = nil, finishesSearch: Bool = true
    ) async {
        let resolvedBatch: SpotlightSearchBatch
        if let batch {
            resolvedBatch = batch
        } else {
            resolvedBatch = await coordinator.search(query: query)
        }
        guard !Task.isCancelled else { return }
        applySearchBatch(
            query: query, leadingItems: leadingItems, webFallback: webFallback,
            batch: resolvedBatch, finishesSearch: finishesSearch
        )
    }

    private func applySearchBatch(
        query: String, leadingItems: [SpotlightPanelItem], webFallback: String? = nil,
        batch: SpotlightSearchBatch, finishesSearch: Bool
    ) {
        guard commandRun == nil else { return }
        searchErrors = batch.errors
        let combined = Self.mergedSearchItems(
            leadingItems: leadingItems, currentItems: items, results: batch.results, query: query
        )
        if combined.isEmpty, batch.errors.isEmpty, let webFallback {
            startWebSearch(webFallback)
            return
        }
        if finishesSearch { isSearching = false }
        updateItems(combined)
    }

    // Local intents

    private func makeIntentCard(for intent: SpotlightIntent) -> SpotlightIntentCard? {
        switch intent {
        case .calculation(let expression, let value):
            return SpotlightIntentCard(
                id: "intent-calculation", intent: intent, title: localizedString("Calculator"),
                amount: expression, result: value, detail: "",
                systemImage: "equal.circle", copyValue: value)
        case .calculationPipeline(let plan):
            let output = SpotlightCalculationPipeline.evaluate(plan)
            guard plan.requiresRates || output != nil else { return nil }
            let title: String
            if plan.requiresRates {
                title = localizedString("Currency conversion")
            } else if case .unit? = output?.kind {
                title = localizedString("Unit conversion")
            } else {
                title = localizedString("Calculator")
            }
            let result = output.map(Self.spotlightCalculationOutput) ?? localizedString("Converting…")
            let detail: String
            if let date = output?.rateDate {
                detail = String(format: localizedString("Rate as of %@"), date)
            } else if plan.requiresRates {
                detail = String(format: localizedString("Getting exchange rates to %@…"), plan.currencyTarget)
            } else {
                detail = ""
            }
            return SpotlightIntentCard(
                id: "intent-calculation-pipeline", intent: intent, title: title,
                amount: plan.source, result: result, detail: detail,
                systemImage: plan.requiresRates ? "arrow.left.arrow.right.circle" : "equal.circle",
                isLoading: plan.requiresRates, copyValue: output.map(Self.spotlightCalculationOutput))
        case .conversion(let amount, let from, let to):
            let source = Self.spotlightNumber(amount) + " " + from
            return SpotlightIntentCard(
                id: "intent-conversion", intent: intent, title: localizedString("Currency conversion"),
                amount: source, result: localizedString("Converting…"),
                detail: String(format: localizedString("Getting exchange rates to %@…"), to),
                systemImage: "arrow.left.arrow.right.circle", isLoading: true)
        case .unitConversion(let amount, let from, let to, let value):
            let source = Self.spotlightUnitNumber(amount) + " " + from
            let result = Self.spotlightUnitNumber(value) + " " + to
            return SpotlightIntentCard(
                id: "intent-unit", intent: intent, title: localizedString("Unit conversion"),
                amount: source, result: result, detail: "",
                systemImage: "ruler", copyValue: result)
        case .worldClock(let zone):
            let value = Self.worldClockString(zone: zone)
            return SpotlightIntentCard(
                id: "intent-world-clock", intent: intent, title: localizedString("Time"),
                amount: String(format: localizedString("Time in %@"), zone), result: value,
                detail: "", systemImage: "clock", copyValue: value)
        case .dateAnswer(let answer):
            return SpotlightIntentCard(
                id: "intent-date", intent: intent, title: localizedString("Date and time"),
                amount: localizedString("Answer"), result: answer,
                detail: "", systemImage: "calendar", copyValue: answer)
        case .weather(let location, let date):
            let day = Calendar.current.isDateInToday(date)
                ? "" : date.formatted(date: .abbreviated, time: .omitted)
            return SpotlightIntentCard(
                id: "intent-weather", intent: intent, title: localizedString("Weather"),
                amount: location ?? localizedString("Current location"), result: "",
                detail: day, systemImage: "cloud.sun", isLoading: true)
        case .mailSearch(let query, let date, let endDate, _, _):
            let label: String
            if !query.isEmpty {
                label = query
            } else if let date, let endDate, !Calendar.current.isDate(date, inSameDayAs: endDate) {
                let start = date.formatted(date: .abbreviated, time: .omitted)
                let end = endDate.formatted(date: .abbreviated, time: .omitted)
                label = "\(start) – \(end)"
            } else {
                label = date?.formatted(date: .abbreviated, time: .omitted) ?? localizedString("Mail")
            }
            return SpotlightIntentCard(
                id: "intent-mail-search", intent: intent, title: localizedString("Mail"),
                amount: label, result: "", detail: "", systemImage: "envelope", isLoading: true)
        case .calendarSearch(let query, let date, _, _):
            let label = !query.isEmpty ? query : date?.formatted(date: .abbreviated, time: .omitted) ?? localizedString("Calendar")
            return SpotlightIntentCard(
                id: "intent-calendar-search", intent: intent, title: localizedString("Calendar"),
                amount: label, result: "", detail: "", systemImage: "calendar", isLoading: true)
        case .webSearch(let query):
            return SpotlightIntentCard(
                id: "intent-web-search", intent: intent, title: localizedString("Web search"),
                amount: query, result: "", detail: "", systemImage: "globe", isLoading: true)
        case .timer(let minutes):
            let duration = formatMinutes(minutes)
            return SpotlightIntentCard(
                id: "intent-timer", intent: intent, title: localizedString("Timer"),
                amount: duration, result: String(format: localizedString("Start a %@ timer"), duration),
                detail: localizedString("Notification when it ends"),
                systemImage: "timer")
        case .fileSearch:
            return nil
        case .openWebsite(let url):
            return SpotlightIntentCard(
                id: "intent-website", intent: intent, title: localizedString("Website"),
                amount: localizedString("Open in browser"), result: url,
                detail: "", systemImage: "globe")
        case .openSystemSettings(let target):
            return SpotlightIntentCard(
                id: "intent-settings", intent: intent, title: localizedString("System Settings"),
                amount: localizedString("Open settings"), result: target.isEmpty ? localizedString("System Settings") : target,
                detail: "", systemImage: "gearshape")
        case .copyText(let payload):
            let preview = payload.count > 120 ? String(payload.prefix(120)) + "…" : payload
            return SpotlightIntentCard(
                id: "intent-copy", intent: intent, title: localizedString("Copy"),
                amount: localizedString("Text"), result: preview,
                detail: "",
                systemImage: "doc.on.doc", copyValue: payload)
        case .note(let title, let text):
            let detail = text
            return SpotlightIntentCard(
                id: "intent-note", intent: intent, title: localizedString("Note"),
                amount: localizedString("New note"), result: title, detail: detail,
                systemImage: "note.text")
        case .event(let title, let start, let end, let isAllDay):
            let interval = isAllDay
                ? start.formatted(date: .long, time: .omitted)
                : String(format: "%@ – %@", start.formatted(date: .abbreviated, time: .shortened), end.formatted(date: .abbreviated, time: .shortened))
            return SpotlightIntentCard(
                id: "intent-event", intent: intent, title: localizedString("Calendar event"),
                amount: localizedString("New event"), result: title,
                detail: interval,
                systemImage: "calendar.badge.plus")
        case .calendarEvent(let title, let start, let end, let isAllDay, let calendarName):
            let interval = isAllDay
                ? start.formatted(date: .long, time: .omitted)
                : String(format: "%@ – %@", start.formatted(date: .abbreviated, time: .shortened), end.formatted(date: .abbreviated, time: .shortened))
            return SpotlightIntentCard(
                id: "intent-event", intent: intent, title: localizedString("Calendar event"),
                amount: localizedString("New event"), result: title,
                detail: "\(interval) · \(calendarName)",
                systemImage: "calendar.badge.plus")
        case .reminder(let title, let due):
            let dueText = due.map { String(format: localizedString("Due %@"), $0.formatted(date: .abbreviated, time: .shortened)) }
                ?? localizedString("No due date")
            return SpotlightIntentCard(
                id: "intent-reminder", intent: intent, title: localizedString("Reminder"),
                amount: localizedString("New reminder"), result: title,
                detail: dueText,
                systemImage: "checklist")
        case .systemCommand(let command):
            return SpotlightIntentCard(
                id: "intent-system-command", intent: intent, title: localizedString("System"),
                amount: localizedString("System command"), result: Self.systemCommandLabel(command),
                detail: "", systemImage: "switch.2")
        case .application(let query):
            return SpotlightIntentCard(
                id: "intent-application", intent: intent, title: localizedString("Application"),
                amount: localizedString("Application"), result: query,
                detail: "", systemImage: "app")
        }
    }

    @discardableResult
    private func startAsyncIntent(_ intent: SpotlightIntent, cardID: String) -> Bool {
        switch intent {
        case .calculationPipeline(let plan) where plan.requiresRates:
            startRateCalculation(cardID: cardID, plan: plan)
            return true
        case .conversion(let amount, let from, let to):
            startRateConversion(cardID: cardID, amount: amount, from: from, to: to)
            return true
        case .weather(let location, let date):
            startWeather(cardID: cardID, location: location, date: date)
            return true
        case .mailSearch, .calendarSearch:
            startPersonalSearch(intent)
            return true
        case .webSearch(let query):
            startWebSearch(query)
            return true
        default:
            return false
        }
    }

    private func startWeather(cardID: String, location: String?, date: Date) {
        isSearching = true
        let token = generation
        weatherTask = Task { [weak self] in
            do {
                let forecast = try await SpotlightWeatherService.shared.forecast(location: location, date: date)
                guard let self, !Task.isCancelled, self.generation == token else { return }
                guard let index = self.items.firstIndex(where: { $0.id == cardID }),
                    case .intent(var card) = self.items[index]
                else {
                    self.isSearching = false
                    self.weatherTask = nil
                    return
                }
                card.result = forecast.temperatureText
                card.amount = forecast.place
                card.detail = forecast.detail
                card.systemImage = forecast.systemImage
                card.isLoading = false
                card.copyValue = forecast.copyText
                self.items[index] = .intent(card)
                self.isSearching = false
                self.weatherTask = nil
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.isSearching = false
                self.weatherTask = nil
                self.updateItems([])
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
                NotificationService.shared.send(
                    title: localizedString("Weather unavailable"), body: error.localizedDescription
                )
            }
        }
    }

    private func startPersonalSearch(_ intent: SpotlightIntent) {
        isSearching = true
        let token = generation
        let originalQuery = input
        personalTask = Task { [weak self] in
            do {
                let results: [SpotlightResult]
                let countOnly: Bool
                var totalCount: Int?
                switch intent {
                case .mailSearch(let query, let date, let endDate, let count, let limit):
                    let batch = try await SpotlightMailSource().searchMail(
                        query: query, date: date, endDate: endDate, limit: limit ?? 5,
                        countOnly: count, allowEmptyQuery: true
                    )
                    results = SpotlightMailSource.makeResults(from: batch.hits)
                    countOnly = count
                    if count { totalCount = batch.total }
                case .calendarSearch(let query, let date, let endDate, let count):
                    let resultLimit = count ? 10_000 : 5
                    async let eventResults = SpotlightCalendarSource().search(
                        query: query, limit: resultLimit, date: date, endDate: endDate
                    )
                    async let reminderResults = SpotlightRemindersSource().search(
                        query: query, limit: resultLimit, date: date, endDate: endDate
                    )
                    let (events, reminders) = try await (eventResults, reminderResults)
                    results = SpotlightCalendarSource.mergePersonalResults(
                        events: events, reminders: reminders, query: query,
                        reference: date ?? Date(), limit: resultLimit
                    )
                    countOnly = count
                    if count { totalCount = events.count + reminders.count }
                default:
                    return
                }
                guard let self, !Task.isCancelled, self.generation == token else { return }
                if countOnly {
                    guard var card = self.makeIntentCard(for: intent) else { return }
                    card.result = (totalCount ?? results.count).formatted()
                    card.isLoading = false
                    card.copyValue = card.result
                    self.updateItems([.intent(card)])
                } else if results.isEmpty, self.preferences.spotlightWebSearchEnabled,
                    case .webSearch(let webQuery)? = SpotlightInterpreter.webSearchRequest(originalQuery)
                {
                    self.startWebSearch(webQuery)
                    return
                } else {
                    self.updateItems(results.map { .result($0) })
                }
                self.isSearching = false
                self.personalTask = nil
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.isSearching = false
                self.personalTask = nil
                self.updateItems([])
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private func startWebSearch(_ query: String) {
        isSearching = true
        statusMessage = nil
        statusIsError = false
        let token = generation
        webTask = Task { [weak self] in
            do {
                let results = try await SpotlightWebSearchService.shared.search(query: query)
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.isSearching = false
                self.webTask = nil
                self.updateItems(results.prefix(5).map { .result($0) })
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.isSearching = false
                self.webTask = nil
                self.updateItems([])
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
                NotificationService.shared.send(
                    title: localizedString("Web search unavailable"), body: error.localizedDescription
                )
            }
        }
    }

    private func startRateCalculation(cardID: String, plan: SpotlightCalculationPlan) {
        let token = generation
        rateTask = Task { [weak self] in
            let rates: SpotlightRates.Table?
            if let handler = self?.rateTableHandler {
                rates = await handler()
            } else {
                rates = await SpotlightRates.shared.ratesTable()
            }
            guard let self, !Task.isCancelled, self.generation == token else { return }
            guard let index = self.items.firstIndex(where: { $0.id == cardID }),
                case .intent(var card) = self.items[index]
            else { return }
            card.isLoading = false
            if let output = SpotlightCalculationPipeline.evaluate(plan, rates: rates) {
                let value = Self.spotlightCalculationOutput(output)
                card.result = value
                card.copyValue = value
                card.detail = output.rateDate.map { String(format: localizedString("Rate as of %@"), $0) } ?? ""
            } else {
                card.result = localizedString("Rates unavailable")
                card.detail = localizedString("Check the connection and try again.")
                card.copyValue = nil
            }
            self.items[index] = .intent(card)
        }
    }

    private func startRateConversion(cardID: String, amount: Double, from: String, to: String) {
        let token = generation
        rateTask = Task { [weak self] in
            let converted = await SpotlightRates.shared.convert(amount: amount, from: from, to: to)
            guard let self, !Task.isCancelled, self.generation == token else { return }
            guard let index = self.items.firstIndex(where: { $0.id == cardID }),
                case .intent(var card) = self.items[index]
            else { return }
            card.isLoading = false
            if let converted {
                let value = Self.spotlightNumber(converted.value) + " " + to
                card.result = value
                card.copyValue = value
                card.detail = String(format: localizedString("Rate as of %@"), converted.date)
            } else {
                card.result = localizedString("Rates unavailable")
                card.detail = localizedString("Check the connection and try again.")
                card.copyValue = nil
            }
            self.items[index] = .intent(card)
        }
    }

    private static func spotlightCalculationOutput(_ output: SpotlightCalculationOutput) -> String {
        switch output.kind {
        case .number:
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = .current
            formatter.maximumFractionDigits = 10
            return formatter.string(from: NSNumber(value: output.value)) ?? String(output.value)
        case .unit(let unit):
            return spotlightUnitNumber(output.value) + " " + unit
        case .currency(let code):
            return spotlightNumber(output.value) + " " + code
        }
    }

    private static func worldClockString(zone: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: .now)
    }

    private func formatMinutes(_ minutes: Double) -> String {
        let number = minutes == minutes.rounded()
            ? String(Int(minutes))
            : String(format: "%.1f", minutes)
        return String(format: localizedString("%@ min"), number)
    }

    private static func spotlightNumber(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static func spotlightUnitNumber(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current
        formatter.maximumFractionDigits = 6
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private static func systemCommandLabel(_ command: String) -> String {
        switch command {
        case "shutdown": localizedString("Shut down")
        case "restart": localizedString("Restart")
        case "sleep": localizedString("Sleep")
        case "lock": localizedString("Lock screen")
        case "mute": localizedString("Mute")
        case "volume:up": localizedString("Volume up")
        case "volume:down": localizedString("Volume down")
        case let value where value.hasPrefix("volume:"):
            String(format: localizedString("Volume %@"), String(value.dropFirst(7)))
        default: command
        }
    }

    // Actions

    private func actionToken() -> ActionToken {
        ActionToken(session: sessionGeneration, input: inputGeneration)
    }

    private func isCurrent(_ token: ActionToken) -> Bool {
        token.session == sessionGeneration && token.input == inputGeneration
    }

    private func isCurrentSession(_ token: ActionToken) -> Bool {
        token.session == sessionGeneration
    }

    private func finishAction(_ token: ActionToken, restoreFocus: Bool) {
        guard isCurrent(token) else { return }
        input = ""
        clearsSessionOnHide = true
        onRequestHide?(restoreFocus)
    }

    func performSelected(revealInFinder: Bool = false) {
        if commandRun?.isRunning == false, input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dismissCommandRun()
            return
        }
        guard let item = selectedItem else { return }
        perform(item, revealInFinder: revealInFinder)
    }

    private func confirm(_ item: SpotlightPanelItem) {
        confirmationTask?.cancel()
        confirmedItem = item
        let itemID = item.id
        confirmationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, self.confirmedItem?.id == itemID else { return }
            self.confirmedItem = nil
        }
    }

    private func perform(_ item: SpotlightPanelItem, revealInFinder: Bool) {
        guard !actionInFlight else { return }
        if case .intent(let card) = item, card.isLoading { return }
        confirm(item)
        switch item {
        case .application(let app):
            launchApplication(app)
        case .command(let invocation):
            runCommand(invocation)
        case .result(let result):
            openResult(result, revealInFinder: revealInFinder)
        case .intent(let card):
            performIntent(card)
        }
    }

    private func launchApplication(_ app: SpotlightApplication) {
        let token = actionToken()
        actionInFlight = true
        clearsSessionOnHide = true
        onRequestHide?(false)
        let completion: @MainActor @Sendable (Bool) -> Void = { [weak self] success in
            guard let self else { return }
            self.actionInFlight = false
            if success {
                guard self.isCurrent(token) else { return }
                self.input = ""
            } else {
                self.applicationLaunchFailureHandler(app)
            }
        }
        if let applicationLaunchHandler {
            applicationLaunchHandler(app, completion)
        } else {
            applicationIndex.launch(app, completion: completion)
        }
    }

    private func openResult(_ result: SpotlightResult, revealInFinder: Bool) {
        if revealInFinder, result.kind == .file, let fileURL = result.url {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            clearsSessionOnHide = true
            onRequestHide?(false)
            return
        }
        if result.kind == .message, Int(result.id) != nil {
            input = ""
            let token = actionToken()
            actionInFlight = true
            clearsSessionOnHide = true
            onRequestHide?(false)
            let openMessage = mailOpenHandler
            Task { [weak self] in
                do {
                    let shown = try await openMessage(result.id)
                    guard let self, !Task.isCancelled else { return }
                    self.actionInFlight = false
                    if !shown {
                        guard self.isCurrentSession(token) else { return }
                        self.onRequestShow?()
                        self.statusIsError = true
                        self.statusMessage = localizedString("The item could not be opened.")
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.actionInFlight = false
                    guard self.isCurrentSession(token) else { return }
                    self.onRequestShow?()
                    self.statusIsError = true
                    self.statusMessage = error.localizedDescription
                }
            }
            return
        }
        if result.kind == .event, let uid = SpotlightCalendarSource.eventUID(from: result.id) {
            let token = actionToken()
            Task { [weak self] in
                do {
                    let shown = try await SpotlightCalendarSource.showEvent(uid: uid)
                    guard let self, !Task.isCancelled else { return }
                    if shown {
                        self.finishAction(token, restoreFocus: false)
                    } else {
                        guard self.isCurrent(token) else { return }
                        self.statusIsError = true
                        self.statusMessage = localizedString("The item could not be opened.")
                    }
                } catch {
                    guard let self, !Task.isCancelled, self.isCurrent(token) else { return }
                    self.statusIsError = true
                    self.statusMessage = error.localizedDescription
                }
            }
            return
        }
        guard let target = result.actionURL ?? result.url else {
            if result.preview != nil {
                togglePreview()
            }
            return
        }
        lockInstantAction()
        if NSWorkspace.shared.open(target) {
            input = ""
            clearsSessionOnHide = true
            onRequestHide?(false)
        } else {
            statusIsError = true
            statusMessage = localizedString("The item could not be opened.")
        }
    }

    private func performIntent(_ card: SpotlightIntentCard) {
        guard !card.isLoading else { return }
        switch card.intent {
        case .calculation(_, let value):
            copyText(value, cardID: card.id)
        case .conversion:
            if let copyValue = card.copyValue { copyText(copyValue, cardID: card.id) }
        case .unitConversion, .calculationPipeline:
            if let copyValue = card.copyValue { copyText(copyValue, cardID: card.id) }
        case .worldClock, .dateAnswer:
            if let copyValue = card.copyValue { copyText(copyValue, cardID: card.id) }
        case .weather:
            if let copyValue = card.copyValue { copyText(copyValue, cardID: card.id) }
        case .mailSearch, .calendarSearch:
            if let copyValue = card.copyValue { copyText(copyValue, cardID: card.id) }
        case .webSearch:
            break
        case .copyText(let payload):
            copyText(payload, cardID: card.id)
        case .timer(let minutes):
            let key = "timer:\(minutes)"
            guard lastCompletedCreationKey != key else { return }
            startTimer(minutes: minutes, key: key)
        case .note(let title, let text):
            runCreation {
                try await SpotlightPersonalActions.createNote(title: title, text: text)
            }
        case .event(let title, let start, let end, let isAllDay):
            runCreation {
                try await SpotlightPersonalActions.createEvent(title: title, start: start, end: end, isAllDay: isAllDay)
            }
        case .calendarEvent(let title, let start, let end, let isAllDay, let calendarName):
            runCreation {
                try await SpotlightPersonalActions.createEvent(
                    title: title, start: start, end: end, isAllDay: isAllDay, calendarName: calendarName
                )
            }
        case .reminder(let title, let due):
            runCreation {
                try await SpotlightPersonalActions.addReminder(title: title, due: due)
            }
        case .openWebsite(let value):
            guard let url = normalizedWebsiteURL(value) else {
                statusIsError = true
                statusMessage = localizedString("The website address is invalid.")
                return
            }
            lockInstantAction()
            if NSWorkspace.shared.open(url) {
                clearsSessionOnHide = true
                onRequestHide?(false)
            }
        case .openSystemSettings(let target):
            let url = URL(string: target).flatMap { $0.scheme != nil ? $0 : nil }
                ?? URL(string: "x-apple.systempreferences:")
            if let url {
                lockInstantAction()
                if NSWorkspace.shared.open(url) {
                    clearsSessionOnHide = true
                    onRequestHide?(false)
                }
            }
        case .systemCommand(let command):
            lockInstantAction()
            runSystemCommand(command)
            clearsSessionOnHide = true
            onRequestHide?(false)
        case .fileSearch(let query):
            startSearch(query: query, leadingItems: [])
        case .application(let query):
            if let app = applicationMatches(for: query, limit: 1).first { launchApplication(app) }
        }
    }

    private func copyText(_ value: String, cardID: String) {
        guard !instantActionLocked else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedCardID = cardID
        statusIsError = false
        statusMessage = nil
        lockInstantAction()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, self.copiedCardID == cardID else { return }
            self.copiedCardID = nil
        }
    }

    private func lockInstantAction() {
        instantActionLocked = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.instantActionLocked = false
        }
    }

    private func runCreation(
        operation: @escaping @MainActor () async throws -> String
    ) {
        let token = actionToken()
        actionInFlight = true
        statusMessage = nil
        actionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.actionInFlight = false
                self.actionTask = nil
            }
            do {
                let confirmation = try await operation()
                guard !Task.isCancelled else { return }
                NotificationService.shared.send(title: localizedString("Added"), body: confirmation)
                self.finishAction(token, restoreFocus: true)
            } catch {
                guard !Task.isCancelled, self.isCurrent(token) else { return }
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private func startTimer(minutes: Double, key: String) {
        actionInFlight = true
        actionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.actionInFlight = false
                self.actionTask = nil
            }
            let center = UNUserNotificationCenter.current()
            do {
                let settings = await center.notificationSettings()
                let allowed = [.authorized, .provisional].contains(settings.authorizationStatus)
                guard allowed else {
                    self.statusIsError = true
                    self.statusMessage = localizedString("Notifications are off. Allow them in System Settings.")
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = localizedString("Timer")
                content.body = localizedString("Timer finished")
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(minutes * 60, 1), repeats: false)
                let request = UNNotificationRequest(
                    identifier: "spotlight-timer-\(UUID().uuidString)", content: content, trigger: trigger)
                try await center.add(request)
                guard !Task.isCancelled else { return }
                self.lastCompletedCreationKey = key
                self.statusIsError = false
                self.statusMessage = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private func normalizedWebsiteURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: candidate), url.host() != nil else { return nil }
        return url
    }

    private func runSystemCommand(_ command: String) {
        switch command {
        case "lock":
            launchExecutable(
                "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession",
                ["-suspend"])
        case "sleep":
            launchExecutable("/usr/bin/pmset", ["sleepnow"])
        case "shutdown", "restart":
            let script = command == "shutdown"
                ? "tell application \"System Events\" to shut down"
                : "tell application \"System Events\" to restart"
            launchExecutable("/usr/bin/osascript", ["-e", script])
        case "mute":
            launchExecutable("/usr/bin/osascript", ["-e", "set volume output muted true"])
        case "volume:up":
            launchExecutable(
                "/usr/bin/osascript",
                ["-e", "set volume output volume (output volume of (get volume settings) + 10)"])
        case "volume:down":
            launchExecutable(
                "/usr/bin/osascript",
                ["-e", "set volume output volume (output volume of (get volume settings) - 10)"])
        case let value where value.hasPrefix("volume:"):
            if let level = Int(value.dropFirst(7)), (0...100).contains(level) {
                launchExecutable("/usr/bin/osascript", ["-e", "set volume output volume \(level)"])
            }
        default:
            break
        }
    }

    private func launchExecutable(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try? process.run()
    }

    // Commands

    func cancelCurrentAction() {
        sessionGeneration &+= 1
        inputGeneration &+= 1
        searchTask?.cancel()
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        feedbackTask?.cancel()
        confirmationTask?.cancel()
        actionTask?.cancel()
        if commandRun?.isRunning == true { commandProcess?.terminate() }
        commandProcess = nil
        commandRun = nil
        actionInFlight = false
        instantActionLocked = false
        input = ""
    }

    func dismissCommandRun() {
        guard commandRun?.isRunning != true else { return }
        commandRun = nil
        commandProcess = nil
    }

    private func runCommand(_ invocation: SpotlightCommandInvocation) {
        searchTask?.cancel()
        searchTask = nil
        rateTask?.cancel()
        weatherTask?.cancel()
        webTask?.cancel()
        personalTask?.cancel()
        generation &+= 1
        isSearching = false
        if commandRun?.isRunning == true {
            updateItems([])
            return
        }
        switch invocation.mode {
        case .terminal:
            runInTerminal(invocation.input)
        case .inline:
            runInline(invocation)
        }
    }

    private func runInTerminal(_ command: String) {
        let token = actionToken()
        actionInFlight = true
        actionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.actionInFlight = false
                self.actionTask = nil
            }
            do {
                try await SpotlightTerminalLauncher.launch(command)
                self.finishAction(token, restoreFocus: false)
            } catch {
                guard !Task.isCancelled, self.isCurrent(token) else { return }
                self.statusIsError = true
                self.statusMessage = error.localizedDescription
            }
        }
    }

    private func runInline(_ invocation: SpotlightCommandInvocation) {
        let binary = invocation.requiresShell ? URL(fileURLWithPath: "/bin/zsh") : invocation.command.url
        guard let binary else {
            statusIsError = true
            statusMessage = localizedString("Terminal could not run the command.")
            return
        }
        let arguments = invocation.requiresShell ? ["-lic", invocation.input] : invocation.arguments
        var environment = ProcessInfo.processInfo.environment
        if !commandIndex.searchPath.isEmpty { environment["PATH"] = commandIndex.searchPath }
        let process = SpotlightCommandProcess(
            binary: binary,
            arguments: arguments,
            environment: environment,
            directory: FileManager.default.homeDirectoryForCurrentUser
        )
        let id = UUID()
        commandSanitizer = SpotlightOutputSanitizer()
        commandRun = SpotlightCommandRun(id: id, command: invocation.input)
        commandProcess = process
        statusMessage = nil
        updateItems([])
        do {
            try process.start(
                onOutput: { [weak self] chunk in
                    Task { @MainActor [weak self] in
                        guard let self, self.commandRun?.id == id else { return }
                        self.commandRun?.output = self.commandSanitizer.append(chunk)
                    }
                },
                onFinish: { [weak self] code in
                    Task { @MainActor [weak self] in
                        guard let self, self.commandRun?.id == id else { return }
                        self.commandRun?.status = .finished(code)
                        self.commandProcess = nil
                    }
                }
            )
        } catch {
            commandRun?.status = .failed(error.localizedDescription)
            commandProcess = nil
        }
    }
}
