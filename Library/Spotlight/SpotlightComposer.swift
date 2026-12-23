//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

struct SpotlightComposer: NSViewRepresentable {
    @Binding var text: String
    var completion: String
    var placeholder: String
    var isInputEnabled: Bool = true
    var fontSize: CGFloat = 22
    var focusToken: Int
    var onSubmit: () -> Void
    var onRevealInFinder: () -> Void
    var onAcceptCompletion: () -> Void
    var onMoveSelection: (Int) -> Void
    var onSpace: () -> Bool
    var onEscape: () -> Void
    var onHeightChange: (CGFloat) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero

        let field = SpotlightComposerTextView()
        field.setAccessibilityIdentifier("spotlight.composer")
        field.setAccessibilityLabel(localizedString("Search"))
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: fontSize)
        field.drawsBackground = false
        field.isRichText = false
        field.isEditable = isInputEnabled
        field.allowsUndo = true
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.textContainerInset = NSSize(width: 2, height: 4)
        field.minSize = .zero
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.lineFragmentPadding = 0
        field.completion = completion
        field.placeholder = placeholder
        field.string = text
        scroll.documentView = field
        DispatchQueue.main.async { [weak field] in
            guard let field else { return }
            context.coordinator.reportHeight(field)
            if field.window?.firstResponder !== field {
                field.window?.makeFirstResponder(field)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let field = scroll.documentView as? SpotlightComposerTextView else { return }
        context.coordinator.parent = self
        if field.string != text {
            let range = NSRange(location: 0, length: (field.string as NSString).length)
            if field.shouldChangeText(in: range, replacementString: text) {
                field.textStorage?.replaceCharacters(in: range, with: text)
                field.didChangeText()
            }
            field.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        field.font = .systemFont(ofSize: fontSize)
        field.isEditable = isInputEnabled
        field.typingAttributes[.font] = field.font as Any
        field.typingAttributes[.foregroundColor] = NSColor.labelColor
        field.completion = completion
        field.placeholder = placeholder
        field.onSubmit = onSubmit
        field.onRevealInFinder = onRevealInFinder
        field.onAcceptCompletion = onAcceptCompletion
        field.onMoveSelection = onMoveSelection
        field.onSpace = onSpace
        field.onEscape = onEscape
        if context.coordinator.focusToken != focusToken {
            context.coordinator.focusToken = focusToken
            DispatchQueue.main.async { [weak field] in
                guard let field else { return }
                field.window?.makeFirstResponder(field)
                field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
            }
        }
        context.coordinator.reportHeight(field)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SpotlightComposer
        var focusToken: Int
        private var reportedHeight: CGFloat = 0

        init(_ parent: SpotlightComposer) {
            self.parent = parent
            self.focusToken = parent.focusToken
        }

        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? SpotlightComposerTextView else { return }
            parent.text = field.string
            field.needsDisplay = true
            reportHeight(field)
        }

        func reportHeight(_ field: SpotlightComposerTextView) {
            guard let layout = field.layoutManager, let container = field.textContainer else { return }
            layout.ensureLayout(for: container)
            let line = (field.font?.pointSize ?? 22) * 1.3
            let measured = ceil(layout.usedRect(for: container).height + field.textContainerInset.height * 2)
            let height = min(max(measured, ceil(line)), ceil(line * 3) + field.textContainerInset.height * 2)
            guard abs(height - reportedHeight) > 0.5 else { return }
            reportedHeight = height
            let callback = parent.onHeightChange
            DispatchQueue.main.async { callback(height) }
        }
    }
}

final class SpotlightComposerTextView: NSTextView {
    var completion = "" { didSet { needsDisplay = true } }
    var placeholder = "" { didSet { needsDisplay = true } }
    var onSubmit: () -> Void = {}
    var onRevealInFinder: () -> Void = {}
    var onAcceptCompletion: () -> Void = {}
    var onMoveSelection: (Int) -> Void = { _ in }
    var onSpace: () -> Bool = { false }
    var onEscape: () -> Void = {}

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 36 where !hasMarkedText() && !flags.contains(.shift), 76 where !hasMarkedText() && !flags.contains(.shift):
            if flags.contains(.command) {
                onRevealInFinder()
            } else {
                onSubmit()
            }
            return
        case 48 where !hasMarkedText() && !completion.isEmpty:
            onAcceptCompletion()
            return
        case 124 where !hasMarkedText() && !completion.isEmpty && selectedRange().location == (string as NSString).length:
            onAcceptCompletion()
            return
        case 126 where !hasMarkedText() && flags.intersection([.command, .option, .control]).isEmpty:
            onMoveSelection(-1)
            return
        case 125 where !hasMarkedText() && flags.intersection([.command, .option, .control]).isEmpty:
            onMoveSelection(1)
            return
        case 49 where !hasMarkedText() && flags.intersection([.command, .option, .control]).isEmpty:
            if onSpace() { return }
        case 53 where !hasMarkedText():
            onEscape()
            return
        default:
            break
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty || !completion.isEmpty, let layout = layoutManager, let container = textContainer else { return }
        layout.ensureLayout(for: container)
        let characterIndex = string.isEmpty ? 0 : (string as NSString).length
        let glyphIndex = layout.glyphIndexForCharacter(at: characterIndex)
        guard glyphIndex <= layout.numberOfGlyphs, string.isEmpty || layout.numberOfGlyphs > 0 else { return }
        let point: NSPoint
        if string.isEmpty {
            point = NSPoint(x: textContainerInset.width, y: textContainerInset.height)
        } else if glyphIndex < layout.numberOfGlyphs {
            let location = layout.location(forGlyphAt: glyphIndex)
            let line = layout.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            point = NSPoint(
                x: line.origin.x + location.x + textContainerInset.width,
                y: line.origin.y + textContainerInset.height
            )
        } else {
            let last = layout.boundingRect(
                forGlyphRange: NSRange(location: layout.numberOfGlyphs - 1, length: 1), in: container)
            point = NSPoint(x: last.maxX + textContainerInset.width, y: last.minY + textContainerInset.height)
        }
        let value = string.isEmpty ? placeholder : completion
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font as Any,
            .foregroundColor: NSColor.placeholderTextColor,
        ]
        (value as NSString).draw(at: point, withAttributes: attributes)
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }
}
