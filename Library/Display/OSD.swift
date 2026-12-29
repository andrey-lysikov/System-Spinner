//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Combine
import Foundation
import SwiftUI

struct OSDValue: Equatable {
    enum Kind {
        case volume
        case displayBrightness
        case keyboardBacklight
    }

    var value: Float
    var kind: Kind
    var separatorSteps: Int

    init(value: Float = 0.0, kind: Kind = .displayBrightness, separatorSteps: Int = 16) {
        self.value = max(0.0, min(100.0, value))
        self.kind = kind
        self.separatorSteps = separatorSteps
    }

    init(value: Float, kind: Kind, scale: AdjustmentScale) {
        self.init(value: value, kind: kind, separatorSteps: scale.steps)
    }

    static func volume(_ level: Float, isMuted: Bool, scale: AdjustmentScale) -> OSDValue {
        OSDValue(value: isMuted ? 0 : level, kind: .volume, scale: scale)
    }

    static func sliderValue(at location: CGFloat, width: CGFloat, knobWidth: CGFloat) -> Float {
        let travel = max(width - knobWidth, 0)
        guard travel > 0 else { return 0 }
        let progress = min(max((location - knobWidth / 2) / travel, 0), 1)
        return Float(progress * 100)
    }

    var iconName: String {
        switch kind {
        case .displayBrightness:
            return value < 60 ? "sun.min" : "sun.max"
        case .keyboardBacklight:
            return value <= 0 ? "keyboard" : "keyboard.fill"
        case .volume:
            switch value {
            case ...0: return "speaker.slash.fill"
            case ..<33: return "speaker.wave.1.fill"
            case ..<66: return "speaker.wave.2.fill"
            default: return "speaker.wave.3.fill"
            }
        }
    }
}

@MainActor
final class OSDController {
    static let shared = OSDController()
    let valuePublisher = CurrentValueSubject<OSDValue, Never>(OSDValue())
    var currentValue: OSDValue { valuePublisher.value }

    private lazy var window = OSDWindow()
    private var hideTask: Task<Void, Never>?
    private var isHovering = false
    private var isDragging = false
    private static let visibleDuration: Duration = .seconds(1.6)

    private init() {}

    func show(value: Float, kind: OSDValue.Kind = .displayBrightness, scale: AdjustmentScale) {
        show(OSDValue(value: value, kind: kind, scale: scale))
    }

    func show(_ value: OSDValue) {
        valuePublisher.send(value)
        scheduleHide()
        window.showWithAnimation()
    }

    func setHovering(_ hovering: Bool) {
        guard isHovering != hovering else { return }
        isHovering = hovering

        if hovering {
            hideTask?.cancel()
            if window.isVisible {
                window.showWithAnimation()
            }
        } else if !isDragging {
            scheduleHide()
        }
    }

    func setDragging(_ dragging: Bool) {
        guard isDragging != dragging else { return }
        isDragging = dragging

        if dragging {
            hideTask?.cancel()
        } else if !isHovering {
            scheduleHide()
        }
    }

    func setValue(_ newValue: Float) {
        let current = currentValue
        let value = OSDValue(value: newValue, kind: current.kind, separatorSteps: current.separatorSteps)

        switch current.kind {
        case .volume:
            guard DisplayManager.shared.setVolume(value.value) else { return }
        case .displayBrightness:
            guard DisplayManager.shared.setBrightness(value.value) else { return }
        case .keyboardBacklight:
            guard KeyboardController.shared.setBrightness(value.value) else { return }
        }

        valuePublisher.send(value)
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.visibleDuration)
            guard !Task.isCancelled, let self, !self.isHovering, !self.isDragging else { return }
            self.window.hideWithAnimation()
        }
    }
}

@MainActor
final class OSDWindow: NSPanel {
    private let hostingView: NSHostingView<OSDView>
    private static let pillSize = NSSize(width: 308, height: 64)
    private static let shadowInset: CGFloat = 24
    private static let trailingInset: CGFloat = 12
    private static let topInset: CGFloat = 8
    private static let windowSize = NSSize(
        width: pillSize.width + shadowInset * 2,
        height: pillSize.height + shadowInset * 2
    )

    private var generation = 0
    private var isPresented = false
    private var activeSpaceObserver: Any?
    private var applicationActivationObserver: Any?
    private var screenParametersObserver: Any?

    @objc(_hasActiveAppearance) dynamic func _hasActiveAppearance() -> Bool { true }

    init() {
        hostingView = NSHostingView(rootView: OSDView())

        super.init(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .screenSaver
        appearance = NSAppearance(named: .darkAqua)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false

        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.frame = NSRect(origin: .zero, size: Self.windowSize)
        hostingView.autoresizingMask = [.width, .height]
        contentView = hostingView

        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenContextDidChange()
            }
        }
        applicationActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenContextDidChange()
            }
        }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenContextDidChange()
            }
        }
    }

    isolated deinit {
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
        }
        if let applicationActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(applicationActivationObserver)
        }
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
    }
    
    func showWithAnimation() {
        isPresented = true
        generation += 1
        let target = targetFrame()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            setFrame(target, display: false)
            alphaValue = 1.0
            orderFrontRegardless()
            return
        }

        if isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                self.animator().setFrame(target, display: true)
                self.animator().alphaValue = 1.0
            }
            return
        }

        setFrame(target.offsetBy(dx: 0, dy: 12), display: false)
        alphaValue = 0.0
        orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrame(target, display: true)
            self.animator().alphaValue = 1.0
        }
    }

    func hideWithAnimation() {
        isPresented = false
        let token = generation
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor [weak self = self] in
                guard let self, generation == token, alphaValue == 0.0 else { return }
                orderOut(nil)
            }
        }
    }

    private func screenContextDidChange() {
        guard isPresented else { return }
        Task { @MainActor [weak self] in
            guard let self, isPresented else { return }
            showWithAnimation()
            orderFrontRegardless()
        }
    }

    private func targetFrame() -> NSRect {
        guard let screen = Self.activeScreen() else { return frame }
        let screenFrame = screen.frame
        let menuBarHeight = screenFrame.maxY - screen.visibleFrame.maxY
        let pillFrame = NSRect(
            x: screenFrame.maxX - Self.pillSize.width - Self.trailingInset,
            y: screenFrame.maxY - menuBarHeight - Self.topInset - Self.pillSize.height,
            width: Self.pillSize.width,
            height: Self.pillSize.height
        )

        return pillFrame.insetBy(dx: -Self.shadowInset, dy: -Self.shadowInset)
    }

    private static func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
    }
}

struct OSDView: View {
    @State private var value: OSDValue

    @MainActor
    init() {
        _value = State(initialValue: OSDController.shared.currentValue)
    }

    var body: some View {
        OSDIndicatorView(value: value)
            .padding(24)
            .onReceive(OSDController.shared.valuePublisher) {
                value = $0
            }
    }
}

struct OSDIndicatorView: View {
    let value: OSDValue

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var isDarkSystemTheme = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let knobSize = NSSize(width: 20, height: 20)
    private let themeChangedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")

    private var foregroundTint: Color {
        isDarkSystemTheme ? .white : .black
    }

    var body: some View {
        let content = HStack(spacing: 16) {
            icon
            Group {
                if isHovering || isDragging {
                    slider
                        .transition(.opacity)
                } else {
                    segmentedScale
                        .transition(.opacity)
                }
            }
        }
        .foregroundStyle(foregroundTint)
        .padding(.horizontal, 24)
        .frame(width: 308, height: 64)

        GlassEffectContainer { content }
            .frame(width: 308, height: 64)
            .onHover {
                isHovering = $0
                OSDController.shared.setHovering($0)
            }
            .onAppear(perform: updateSystemTheme)
            .onReceive(DistributedNotificationCenter.default.publisher(for: themeChangedNotification)) { _ in
                updateSystemTheme()
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: value.value)
            .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: isHovering)
    }

    @ViewBuilder
    private var icon: some View {
        let image = Image(systemName: value.iconName, variableValue: Double(value.value) / 100)
            .font(.system(size: 24, weight: .medium))
            .frame(width: 32)

        if reduceMotion {
            image
        } else {
            image.contentTransition(.symbolEffect(.replace))
        }
    }

    private var segmentedScale: some View {
        HStack(spacing: 3) {
            ForEach(0 ..< max(value.separatorSteps, 1), id: \.self) { index in
                segment(fill: segmentFill(at: index))
            }
        }
        .frame(height: knobSize.height)
    }

    private func segment(fill: CGFloat) -> some View {
        Capsule()
            .fill(foregroundTint.opacity(0.28))
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule()
                        .fill(foregroundTint)
                        .frame(width: geometry.size.width * fill)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 3)
    }

    private func updateSystemTheme() {
        let appearance = NSApplication.shared.effectiveAppearance
        isDarkSystemTheme = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func segmentFill(at index: Int) -> CGFloat {
        let steps = max(value.separatorSteps, 1)
        return min(max(CGFloat(value.value / 100) * CGFloat(steps) - CGFloat(index), 0), 1)
    }

    private var slider: some View {
        GeometryReader { geometry in
            let progress = CGFloat(value.value / 100)
            let travel = max(geometry.size.width - knobSize.width, 0)
            let offset = travel * progress

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule()
                            .stroke(foregroundTint.opacity(0.16), lineWidth: 0.5)
                    }
                    .frame(height: 2)

                Capsule()
                    .fill(.thinMaterial)
                    .overlay {
                        Capsule()
                            .fill(foregroundTint.opacity(0.35))
                    }
                    .frame(width: offset + knobSize.width / 2, height: 2)

                GlassEffectContainer(cornerRadius: knobSize.height / 2) {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.4), .white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            Circle()
                                .stroke(foregroundTint.opacity(0.2), lineWidth: 0.5)
                        }
                }
                .frame(width: knobSize.width, height: knobSize.height)
                .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
                .offset(x: offset)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard geometry.size.width > knobSize.width else { return }
                        if !isDragging {
                            isDragging = true
                            OSDController.shared.setDragging(true)
                        }
                        updateSliderValue(at: gesture.location.x, width: geometry.size.width)
                    }
                    .onEnded { gesture in
                        updateSliderValue(at: gesture.location.x, width: geometry.size.width)
                        isDragging = false
                        OSDController.shared.setDragging(false)
                    }
            )
            .onDisappear {
                guard isDragging else { return }
                isDragging = false
                OSDController.shared.setDragging(false)
            }
        }
        .frame(height: knobSize.height)
    }

    private func updateSliderValue(at location: CGFloat, width: CGFloat) {
        OSDController.shared.setValue(OSDValue.sliderValue(at: location, width: width, knobWidth: knobSize.width))
    }
}

struct GlassEffectContainer<Content: View>: NSViewRepresentable {
    let content: Content

    private let cornerRadius: CGFloat
    private let style: NSGlassEffectView.Style = .clear

    init(cornerRadius: CGFloat = 32, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(rootView: content)
    }

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glassView = NSGlassEffectView(frame: .zero)
        glassView.cornerRadius = cornerRadius
        glassView.style = style

        let hostingView = context.coordinator.hostingView
        hostingView.frame = glassView.bounds
        hostingView.autoresizingMask = [.width, .height]
        glassView.contentView = hostingView
        return glassView
    }

    func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.cornerRadius = cornerRadius
        nsView.style = style
        context.coordinator.hostingView.rootView = content
        context.coordinator.hostingView.frame = nsView.bounds
    }

    @MainActor
    final class Coordinator {
        let hostingView: NSHostingView<Content>

        init(rootView: Content) {
            hostingView = NSHostingView(rootView: rootView)
        }
    }
}
