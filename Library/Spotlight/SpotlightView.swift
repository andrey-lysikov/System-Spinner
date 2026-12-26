//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

struct SpotlightView: View {
    @Bindable var viewModel: SpotlightViewModel
    var onHeightChange: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var composerHeight: CGFloat = 36
    @State private var controlsHeight: CGFloat = 64
    @State private var resultsContentHeight: CGFloat = 0

    private var reduceMotion: Bool {
        accessibilityReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        VStack(spacing: 0) {
            resultsArea
            if hasVisibleContentBeyondInput {
                Divider().padding(.horizontal, 14)
            }
            VStack(spacing: 0) {
                if viewModel.commandRun != nil || !viewModel.searchErrors.isEmpty || viewModel.statusMessage != nil {
                    footerStatus
                }
                inputRow
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                controlsHeight = $0
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            onHeightChange($0)
        }
        .background {
            SpotlightMaterialBackground()
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
        .onAppear { viewModel.requestFocus() }
    }

    private var displayItems: [SpotlightPanelItem] {
        if let confirmedItem = viewModel.confirmedItem { return [confirmedItem] }
        return viewModel.items
    }

    private var hasVisibleContentBeyondInput: Bool {
        !displayItems.isEmpty || viewModel.commandRun != nil
            || !viewModel.searchErrors.isEmpty || viewModel.statusMessage != nil
    }

    private var inputRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            SpotlightComposer(
                text: $viewModel.input,
                completion: viewModel.completion,
                placeholder: "",
                isInputEnabled: !viewModel.isInputLocked,
                fontSize: 22,
                focusToken: viewModel.focusToken,
                onSubmit: { viewModel.performSelected() },
                onRevealInFinder: { viewModel.performSelected(revealInFinder: true) },
                onAcceptCompletion: { viewModel.acceptCompletion() },
                onMoveSelection: { viewModel.moveSelection(by: $0) },
                onSpace: { viewModel.handlePreviewKey() },
                onEscape: { viewModel.requestClose() }
            ) { height in
                composerHeight = height
            }
            .frame(height: composerHeight)
            .frame(maxWidth: .infinity)

            if viewModel.showsActivity {
                ProgressView()
                    .controlSize(.small)
                    .progressViewStyle(.circular)
                    .frame(width: 20, height: 20, alignment: .center)
                    .accessibilityLabel(localizedString("Searching"))
            }

            if viewModel.selectedPreview != nil {
                Button {
                    viewModel.togglePreview()
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(localizedString("Quick Look"))
                .accessibilityLabel(localizedString("Quick Look"))
            }

            if !viewModel.input.isEmpty || viewModel.showsActivity || viewModel.commandRun != nil {
                Button(action: viewModel.cancelCurrentAction) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(viewModel.showsActivity ? localizedString("Stop") : localizedString("Clear search"))
                .accessibilityLabel(viewModel.showsActivity ? localizedString("Stop") : localizedString("Clear search"))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background { Color.clear.gesture(WindowDragGesture()) }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }

    private var resultsViewportHeight: CGFloat {
        let available = max(viewModel.heightLimit - controlsHeight - 1, 64)
        return SpotlightPanelPlacement.automaticResultsHeight(
            contentHeight: resultsContentHeight,
            itemCount: displayItems.count,
            available: available
        )
    }

    @ViewBuilder
    private var resultsArea: some View {
        if displayItems.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(displayItems) { item in
                            SpotlightItemRow(
                                item: item,
                                isSelected: viewModel.selectedID == item.id,
                                showsSelection: displayItems.count > 1,
                                showsConfirmation: showsConfirmation(item)
                            )
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                viewModel.select(id: item.id)
                                viewModel.performSelected()
                            }
                            .onTapGesture {
                                viewModel.select(id: item.id)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        resultsContentHeight = $0
                    }
                }
                .onChange(of: viewModel.selectedID) { _, newValue in
                    guard let newValue else { return }
                    if reduceMotion {
                        proxy.scrollTo(newValue, anchor: .center)
                    } else {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }
            .frame(height: resultsViewportHeight)
            .frame(maxWidth: .infinity)
            .clipped()
            .layoutPriority(0)
        }
    }

    private func showsConfirmation(_ item: SpotlightPanelItem) -> Bool {
        if case .intent(let card) = item, viewModel.copiedCardID == card.id { return true }
        return viewModel.confirmedItem?.id == item.id
    }

    @ViewBuilder
    private var emptyState: some View {
        if viewModel.commandRun != nil {
            commandRunCard
        }
    }

    @ViewBuilder
    private var footerStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let run = viewModel.commandRun, !viewModel.items.isEmpty {
                commandRunSummary(run)
            }
            if !viewModel.searchErrors.isEmpty {
                Text(viewModel.searchErrors.joined(separator: "\n"))
                    .font(.caption)
                    .foregroundStyle(Color.accentCritical)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            if let status = viewModel.statusMessage {
                Text(verbatim: status)
                    .font(.callout)
                    .foregroundStyle(viewModel.statusIsError ? Color.accentCritical : Color.accentNormal)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var commandRunCard: some View {
        VStack(spacing: 8) {
            if let run = viewModel.commandRun {
                commandRunHeader(run)
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(verbatim: run.output.isEmpty ? localizedString("No output yet") : run.output)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(run.output.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                            .id("spotlight-command-output")
                    }
                    .onChange(of: run.output) { _, _ in
                        proxy.scrollTo("spotlight-command-output", anchor: .bottom)
                    }
                }
                .frame(maxHeight: .infinity)
                .background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func commandRunSummary(_ run: SpotlightCommandRun) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: run.command)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
            Spacer(minLength: 4)
            if !run.isRunning {
                Text(verbatim: commandStatusLabel(run))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func commandRunHeader(_ run: SpotlightCommandRun) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
            Text(verbatim: run.command)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
            Spacer(minLength: 8)
            if !run.isRunning {
                Text(verbatim: commandStatusLabel(run))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func commandStatusLabel(_ run: SpotlightCommandRun) -> String {
        switch run.status {
        case .running: ""
        case .finished(let code): String(format: localizedString("Exit code %d"), code)
        case .failed(let message): message
        }
    }
}

private struct SpotlightItemRow: View {
    let item: SpotlightPanelItem
    let isSelected: Bool
    let showsSelection: Bool
    let showsConfirmation: Bool

    var body: some View {
        HStack(spacing: 12) {
            icon
            content
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .padding(.vertical, rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected && showsSelection {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.accentNormal.opacity(0.22))
            }
        }
        .overlay {
            if isSelected && showsSelection {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.accentNormal.opacity(0.35), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var rowVerticalPadding: CGFloat {
        if case .intent = item { return 11 }
        return 7
    }

    @ViewBuilder
    private var icon: some View {
        switch item {
        case .application(let app):
            Image(nsImage: app.icon)
                .renderingMode(.original)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
        case .command:
            applicationIcon(path: Self.terminalApplicationPath, size: 32)
        case .intent(let card):
            if let path = Self.applicationPath(for: card.intent) {
                applicationIcon(path: path, size: 34)
            } else {
                Image(systemName: card.systemImage)
                    .font(.system(size: 24))
                    .foregroundStyle(Color.accentNormal)
                    .frame(width: 34, height: 34)
            }
        case .result(let result):
            if [.file, .application].contains(result.kind), let url = result.url, url.isFileURL {
                applicationIcon(url: url, size: 30)
            } else if let path = Self.applicationPath(for: result.kind) {
                applicationIcon(path: path, size: 30)
            } else {
                Image(systemName: Self.symbol(for: result.kind))
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
        }
    }

    private static let terminalApplicationPath = "/System/Applications/Utilities/Terminal.app"

    private func applicationIcon(path: String, size: CGFloat) -> some View {
        applicationIcon(url: URL(fileURLWithPath: path), size: size)
    }

    private func applicationIcon(url: URL, size: CGFloat) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }

    private static func applicationPath(for kind: SpotlightResultKind) -> String? {
        switch kind {
        case .contact: "/System/Applications/Contacts.app"
        case .event: "/System/Applications/Calendar.app"
        case .reminder: "/System/Applications/Reminders.app"
        case .note: "/System/Applications/Notes.app"
        case .message: "/System/Applications/Mail.app"
        case .application, .file, .web: nil
        }
    }

    private static func applicationPath(for intent: SpotlightIntent) -> String? {
        switch intent {
        case .weather: "/System/Applications/Weather.app"
        case .mailSearch: "/System/Applications/Mail.app"
        case .calendarSearch, .event, .calendarEvent: "/System/Applications/Calendar.app"
        case .timer: "/System/Applications/Clock.app"
        case .note: "/System/Applications/Notes.app"
        case .reminder: "/System/Applications/Reminders.app"
        case .openSystemSettings: "/System/Applications/System Settings.app"
        default: nil
        }
    }

    @ViewBuilder
    private var content: some View {
        switch item {
        case .application(let app):
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.name)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                Text(verbatim: localizedString("Application"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .command(let invocation):
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: invocation.input)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Text(invocation.mode == .terminal
                    ? localizedString("Command · Enter to run in Terminal")
                    : localizedString("Command · Enter to run"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .intent(let card):
            if card.isLoading {
                Text(verbatim: loadingTitle(for: card))
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                    .frame(minHeight: 34, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: card.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if !card.amount.isEmpty {
                            Text(verbatim: card.amount)
                                .font(isCalculation ? .system(size: 20, weight: .semibold) : .callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if isCalculation, !card.amount.isEmpty, !card.result.isEmpty {
                            Text(verbatim: "=")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        if !card.result.isEmpty {
                            Text(verbatim: card.result)
                                .font(.system(size: 20, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .frame(minHeight: 28, alignment: .leading)
                    if !card.detail.isEmpty {
                        Text(verbatim: card.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        case .result(let result):
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: result.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                if !result.subtitle.isEmpty {
                    Text(verbatim: result.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !result.detail.isEmpty {
                    Text(verbatim: result.detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if case .intent(let card) = item, card.isLoading {
                ProgressView()
                    .controlSize(.regular)
                    .progressViewStyle(.circular)
                    .scaleEffect(0.75)
                    .frame(width: 28, height: 34, alignment: .center)
                    .accessibilityLabel(localizedString("Searching"))
            } else {
                if case .result(let result) = item, let date = result.date {
                    Text(verbatim: date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if showsConfirmation {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentNormal)
                        .font(.callout)
                } else if isSelected {
                    Text(verbatim: actionHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if item.preview != nil {
                        Text("Space — \(localizedString("Quick Look"))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func loadingTitle(for card: SpotlightIntentCard) -> String {
        switch card.intent {
        case .mailSearch: localizedString("Searching in Mail")
        case .calendarSearch: localizedString("Searching in Calendar")
        case .webSearch: localizedString("Web search")
        case .fileSearch: card.title
        default: card.title
        }
    }

    private var isCalculation: Bool {
        guard case .intent(let card) = item else { return false }
        return switch card.intent {
        case .calculation, .conversion, .unitConversion: true
        default: false
        }
    }

    private var actionHint: String {
        switch item {
        case .command:
            return localizedString("Enter to run")
        case .intent(let card):
            if card.copyValue != nil { return localizedString("Enter to copy") }
            switch card.intent {
            case .note, .event, .calendarEvent, .reminder: return localizedString("Enter to create")
            case .timer: return localizedString("Enter to start")
            case .mailSearch, .calendarSearch, .webSearch: return ""
            case .systemCommand: return localizedString("Enter to run")
            default: return localizedString("Enter to open")
            }
        default:
            return localizedString("Enter to open")
        }
    }

    private static func symbol(for kind: SpotlightResultKind) -> String {
        switch kind {
        case .application: "app"
        case .file: "doc"
        case .contact: "person.crop.circle"
        case .event: "calendar"
        case .reminder: "checklist"
        case .note: "note.text"
        case .message: "envelope"
        case .web: "globe"
        }
    }
}

private struct SpotlightMaterialBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}


private extension Color {
    static var accentNormal: Color { Color(nsColor: AccentPalette.normal) }
    static var accentCritical: Color { Color(nsColor: AccentPalette.critical) }
}
