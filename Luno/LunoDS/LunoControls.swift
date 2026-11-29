//
//  LunoControls.swift
//  Luno
//
//  LunoDS components: buttons, cards, chips, inputs, toggles, checkboxes,
//  tabs, menus, tooltips, progress bars, icon tiles and avatar stacks.
//  Everything clickable uses the shared press feel (LunoPressable).
//

import SwiftUI

// MARK: - Buttons

enum LunoButtonKind {
    /// Yellow: the one main action.
    case primary
    /// White: everything else.
    case secondary
    /// Red: deletes and stops.
    case danger
    /// Any accent fill (subagent colours, lime highlights).
    case tinted(Color)
    /// Square, icon only, like the gear and search buttons in ref-1.
    case icon
}

struct LunoButtonStyle: ButtonStyle {
    let kind: LunoButtonKind
    var size: ControlSize = .regular

    func makeBody(configuration: Configuration) -> some View {
        LunoButtonBody(configuration: configuration, kind: kind, size: size)
    }
}

private struct LunoButtonBody: View {
    @Environment(\.lunoPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    let configuration: ButtonStyleConfiguration
    let kind: LunoButtonKind
    let size: ControlSize

    private var fill: Color? {
        switch kind {
        case .primary: LunoDS.Colors.lunoYellow
        case .secondary, .icon: nil
        case .danger: LunoDS.Colors.errorRed
        case .tinted(let color): color
        }
    }

    private var foreground: Color {
        if !isEnabled { return palette.secondaryText }
        if case .secondary = kind { return palette.text }
        if case .icon = kind { return palette.text }
        return LunoDS.Colors.onAccent
    }

    private var isSmall: Bool { size == .small || size == .mini }

    var body: some View {
        LunoPressable(isPressed: configuration.isPressed, fill: fill, radius: LunoDS.Radius.button,
                      border: LunoDS.Border.small, restingShadow: isSmall ? CGSize(width: 3, height: 4) : LunoDS.Shadow.small) {
            if case .icon = kind {
                configuration.label
                    .font(LunoDS.bodyFont(size: isSmall ? 13 : 16, weight: .semibold))
                    .frame(width: isSmall ? 30 : 40, height: isSmall ? 30 : 40)
            } else {
                configuration.label
                    .font(LunoDS.bodyFont(size: isSmall ? 12.5 : 14, weight: .semibold))
                    .padding(.horizontal, isSmall ? LunoDS.Spacing.sm : LunoDS.Spacing.md)
                    .frame(minHeight: isSmall ? 30 : 40)
            }
        }
        .foregroundStyle(foreground)
        .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == LunoButtonStyle {
    static func luno(_ kind: LunoButtonKind = .secondary, size: ControlSize = .regular) -> LunoButtonStyle {
        LunoButtonStyle(kind: kind, size: size)
    }
}

/// A labelled button with an optional SF Symbol and a working state.
struct LunoButton: View {
    let title: String
    var systemImage: String?
    var kind: LunoButtonKind = .secondary
    var size: ControlSize = .regular
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isWorking {
                    LunoWorkingDots()
                } else if let systemImage {
                    Image(systemName: systemImage).imageScale(.small)
                }
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(.luno(kind, size: size))
        // Busy, not disabled: it keeps its colour but ignores clicks.
        .allowsHitTesting(!isWorking)
        .accessibilityValue(isWorking ? "Working" : "")
    }
}

/// Square icon-only button with a tooltip naming its action.
struct LunoIconButton: View {
    let systemImage: String
    let help: String
    var size: ControlSize = .regular
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(.luno(.icon, size: size))
            .accessibilityLabel(help)
            .lunoTooltip(help)
    }
}

/// Three dots that pulse in turn: "working on it".
struct LunoWorkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time * 2.4 - Double(index) * 0.35).truncatingRemainder(dividingBy: 1)
                    let lift = reduceMotion ? 0 : max(0, sin(phase * .pi)) * 3
                    Circle().frame(width: 5, height: 5).offset(y: -lift)
                }
            }
        }
        .accessibilityLabel("Working")
    }
}

// MARK: - Cards

/// White card, ink outline, hard shadow. An optional coloured tab sits on its
/// top edge like the folder cards in ref-1. Clickable cards lift on hover.
struct LunoCard<Content: View>: View {
    @Environment(\.lunoPalette) private var palette
    var tab: Color?
    var fill: Color?
    var padding: CGFloat = LunoDS.Spacing.md
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lunoSurface(fill: fill, radius: LunoDS.Radius.card, border: LunoDS.Border.large, shadow: LunoDS.Shadow.small)
        .background(alignment: .topLeading) {
            if let tab {
                LunoCardTab(color: tab).offset(x: 14, y: -11)
            }
        }
        .padding(.top, tab == nil ? 0 : 11)
    }
}

/// The folder tab: a short rounded-top block behind the card's top edge.
private struct LunoCardTab: View {
    @Environment(\.lunoPalette) private var palette
    let color: Color

    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 8, style: .continuous)
            .fill(color)
            .overlay {
                UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 8, style: .continuous)
                    .strokeBorder(palette.line, lineWidth: LunoDS.Border.large)
            }
            .frame(width: 92, height: 22)
    }
}

/// A card that is also a button: the whole card presses and lifts.
struct LunoCardButton<Content: View>: View {
    var fill: Color?
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(LunoDS.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(LunoCardPressStyle(fill: fill))
    }
}

private struct LunoCardPressStyle: ButtonStyle {
    let fill: Color?
    func makeBody(configuration: Configuration) -> some View {
        LunoPressable(isPressed: configuration.isPressed, fill: fill, radius: LunoDS.Radius.card,
                      border: LunoDS.Border.large, restingShadow: LunoDS.Shadow.small) {
            configuration.label
        }
    }
}

// MARK: - Chips

/// Rounded pill with an ink outline and a flat fill: "NEW", "Listening", "Done".
struct LunoChip: View {
    @Environment(\.lunoPalette) private var palette
    let title: String
    var systemImage: String?
    var fill: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(LunoDS.bodyFont(size: 10, weight: .bold)) }
            Text(title).lunoText(.caption).lineLimit(1)
        }
        .foregroundStyle(fill == nil ? palette.text : LunoDS.Colors.onAccent)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule(style: .circular).fill(fill ?? palette.surface))
        .overlay(Capsule(style: .circular).strokeBorder(palette.line, lineWidth: 2))
        .fixedSize()
    }
}

// MARK: - Inputs

/// Text field with a thick outline and hard shadow (ref-1's "Paste link").
/// Focus deepens the shadow; the caret is ink.
struct LunoInput: View {
    @Environment(\.lunoPalette) private var palette
    let placeholder: String
    @Binding var text: String
    var systemImage: String?
    var trailingSystemImage: String?
    var onSubmit: () -> Void = {}
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage).font(LunoDS.bodyFont(size: 14, weight: .bold)).foregroundStyle(palette.text)
            }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(palette.secondaryText))
                .textFieldStyle(.plain)
                .font(LunoDS.font(.body))
                .foregroundStyle(palette.text)
                .tint(palette.text)
                .focused($isFocused)
                .onSubmit(onSubmit)
            if let trailingSystemImage {
                Image(systemName: trailingSystemImage).foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, LunoDS.Spacing.sm)
        .frame(height: 42)
        .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small,
                     shadow: isFocused ? LunoDS.Shadow.large : LunoDS.Shadow.small)
        .animation(LunoDS.Motion.hover, value: isFocused)
        .onTapGesture { isFocused = true }
    }
}

// MARK: - Toggle and checkbox

/// Bordered track that fills green when on; the knob springs across.
struct LunoToggleStyle: ToggleStyle {
    var onFill: Color = LunoDS.Colors.researchGreen

    func makeBody(configuration: Configuration) -> some View {
        LunoToggleBody(configuration: configuration, onFill: onFill)
    }
}

private struct LunoToggleBody: View {
    @Environment(\.lunoPalette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    let configuration: ToggleStyleConfiguration
    let onFill: Color

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: LunoDS.Spacing.sm) {
                configuration.label.lunoText(.callout).foregroundStyle(palette.text)
                Spacer(minLength: LunoDS.Spacing.xs)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .circular)
                        .fill(configuration.isOn ? onFill : palette.mutedFill)
                        .overlay(Capsule(style: .circular).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                        .frame(width: 46, height: 26)
                    Circle()
                        .fill(palette.surface)
                        .overlay(Circle().strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                        .frame(width: 26, height: 26)
                }
                .background(Capsule(style: .circular).fill(palette.shadow).offset(x: 2, y: 3))
                .animation(LunoDS.Motion.stateChange, value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .lunoPointerCursor(isEnabled: isEnabled)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// Square box that fills yellow with a bold check.
struct LunoCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        LunoCheckboxBody(configuration: configuration)
    }
}

private struct LunoCheckboxBody: View {
    @Environment(\.lunoPalette) private var palette
    let configuration: ToggleStyleConfiguration

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: LunoDS.Spacing.xs) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(configuration.isOn ? LunoDS.Colors.lunoYellow : palette.surface)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                    if configuration.isOn {
                        Image(systemName: "checkmark")
                            .font(LunoDS.bodyFont(size: 11, weight: .bold))
                            .foregroundStyle(LunoDS.Colors.onAccent)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.shadow).offset(x: 2, y: 2))
                .animation(LunoDS.Motion.stateChange, value: configuration.isOn)
                configuration.label.lunoText(.callout).foregroundStyle(palette.text)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lunoPointerCursor()
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "Checked" : "Unchecked")
    }
}

extension ToggleStyle where Self == LunoToggleStyle {
    static var luno: LunoToggleStyle { LunoToggleStyle() }
}

extension ToggleStyle where Self == LunoCheckboxStyle {
    static var lunoCheckbox: LunoCheckboxStyle { LunoCheckboxStyle() }
}

// MARK: - Tabs

/// Segments in one outlined bar, divided by ink rules; the selected one is
/// yellow and the fill slides between segments.
struct LunoTabs<Value: Hashable>: View {
    @Environment(\.lunoPalette) private var palette
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if index > 0 { Rectangle().fill(palette.line).frame(width: LunoDS.Border.small) }
                Button { withAnimation(LunoDS.Motion.stateChange) { selection = option.value } } label: {
                    Text(option.title)
                        .font(LunoDS.bodyFont(size: 13, weight: .semibold))
                        .foregroundStyle(selection == option.value ? LunoDS.Colors.onAccent : palette.text)
                        .padding(.horizontal, LunoDS.Spacing.md)
                        .frame(height: 36)
                        .background {
                            if selection == option.value {
                                Rectangle().fill(LunoDS.Colors.lunoYellow).matchedGeometryEffect(id: "selected", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .lunoPointerCursor()
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.button, style: .continuous))
        .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
        .fixedSize()
    }
}

// MARK: - Menu

/// A button that drops an outlined list below it (ref-2's Menu). The list
/// pops from its trigger and closes on choice or on clicking the trigger again.
struct LunoMenu<Value: Hashable>: View {
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var systemImage: String?
    let options: [(value: Value, title: String, systemImage: String?)]
    @Binding var selection: Value
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).imageScale(.small) }
                Text(currentTitle).lineLimit(1)
                Image(systemName: "chevron.down").font(LunoDS.bodyFont(size: 10, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(LunoDS.Motion.stateChange, value: isOpen)
            }
        }
        .buttonStyle(.luno(.secondary))
        .accessibilityLabel("\(title): \(currentTitle)")
        .overlay(alignment: .topLeading) {
            if isOpen {
                list
                    .offset(y: 50)
                    .transition(.lunoPop(anchor: .topLeading, reduceMotion: reduceMotion))
                    .zIndex(10)
            }
        }
        .zIndex(isOpen ? 10 : 0)
    }

    private var currentTitle: String {
        options.first { $0.value == selection }?.title ?? title
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if index > 0 { Rectangle().fill(palette.line.opacity(0.15)).frame(height: 1) }
                LunoMenuRow(title: option.title, systemImage: option.systemImage, isSelected: option.value == selection) {
                    selection = option.value
                    isOpen = false
                }
            }
        }
        .frame(width: 200)
        .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.button, style: .continuous))
        .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
    }
}

private struct LunoMenuRow: View {
    @Environment(\.lunoPalette) private var palette
    let title: String
    let systemImage: String?
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: LunoDS.Spacing.xs) {
                if let systemImage { Image(systemName: systemImage).frame(width: 16) }
                Text(title).font(LunoDS.font(.callout))
                Spacer()
                if isSelected { Image(systemName: "checkmark").font(LunoDS.bodyFont(size: 11, weight: .bold)) }
            }
            .foregroundStyle(isHovering ? LunoDS.Colors.onAccent : palette.text)
            .padding(.horizontal, LunoDS.Spacing.sm)
            .frame(height: 34)
            .background(isHovering ? LunoDS.Colors.lunoYellow : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .lunoPointerCursor()
    }
}

// MARK: - Tooltip

/// Shows a small outlined label above the view after a short hover. Once one
/// tooltip is showing, the next opens instantly (no delay, no animation).
private struct LunoTooltipModifier: ViewModifier {
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    @State private var isShowing = false
    @State private var showTask: Task<Void, Never>?
    nonisolated(unsafe) private static var lastHiddenAt = Date.distantPast

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                showTask?.cancel()
                if hovering {
                    let warm = Date().timeIntervalSince(Self.lastHiddenAt) < 0.8
                    showTask = Task {
                        if !warm { try? await Task.sleep(for: .milliseconds(450)) }
                        guard !Task.isCancelled else { return }
                        if warm { isShowing = true } else { withAnimation(LunoDS.Motion.hover) { isShowing = true } }
                    }
                } else if isShowing {
                    Self.lastHiddenAt = Date()
                    isShowing = false
                }
            }
            .overlay(alignment: .top) {
                if isShowing {
                    Text(text)
                        .font(LunoDS.bodyFont(size: 12, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .lunoSurface(radius: LunoDS.Radius.small, border: 2, shadow: CGSize(width: 2, height: 3))
                        .offset(y: -34)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .zIndex(20)
                }
            }
    }
}

extension View {
    func lunoTooltip(_ text: String) -> some View { modifier(LunoTooltipModifier(text: text)) }
}

// MARK: - Progress

/// Thick outlined bar with a flat coloured fill that springs to its value.
struct LunoProgressBar: View {
    @Environment(\.lunoPalette) private var palette
    let value: Double  // 0...1
    var fill: Color = LunoDS.Colors.lunoYellow
    var height: CGFloat = 18

    var body: some View {
        GeometryReader { geometry in
            let clamped = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(palette.surface)
                Capsule(style: .circular)
                    .fill(fill)
                    .frame(width: max(height, geometry.size.width * clamped))
                    .opacity(clamped > 0 ? 1 : 0)
                Capsule(style: .circular).strokeBorder(palette.line, lineWidth: LunoDS.Border.small)
            }
            .background(Capsule(style: .circular).fill(palette.shadow).offset(x: 3, y: 4))
            .animation(LunoDS.Motion.valueChange, value: clamped)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int((min(max(value, 0), 1)) * 100)) percent")
    }
}

/// A number that counts to its new value instead of jumping.
struct LunoCountingText: View {
    let value: Double
    var format: FloatingPointFormatStyle<Double> = .number.precision(.fractionLength(0))
    var suffix = ""
    var style: LunoDS.TextStyle = .title

    var body: some View {
        Text(value.formatted(format) + suffix)
            .lunoText(style)
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .animation(LunoDS.Motion.valueChange, value: value)
    }
}

// MARK: - Icon tile and avatar stack

/// Coloured square with an ink outline and an icon (ref-1's collection icons).
struct LunoIconTile: View {
    @Environment(\.lunoPalette) private var palette
    let systemImage: String
    var fill: Color = LunoDS.Colors.lunoYellow
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: systemImage)
            .font(LunoDS.bodyFont(size: size * 0.42, weight: .semibold))
            .foregroundStyle(LunoDS.Colors.onAccent)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
            .accessibilityHidden(true)
    }
}

/// Overlapping outlined circles with initials, then "+N" (ref-2 bottom left).
struct LunoAvatarStack: View {
    @Environment(\.lunoPalette) private var palette
    let items: [(initials: String, fill: Color)]
    var maximumShown = 4
    var size: CGFloat = 34

    var body: some View {
        HStack(spacing: -size * 0.22) {
            ForEach(Array(items.prefix(maximumShown).enumerated()), id: \.offset) { _, item in
                circle(item.initials, fill: item.fill)
            }
            if items.count > maximumShown {
                circle("+\(items.count - maximumShown)", fill: LunoDS.Colors.lunoYellow)
            }
        }
    }

    private func circle(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(LunoDS.bodyFont(size: size * 0.36, weight: .bold))
            .foregroundStyle(LunoDS.Colors.onAccent)
            .frame(width: size, height: size)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
    }
}

// MARK: - Decoration (sparingly)

/// Four-point sparkle, as in ref-2 and ref-3.
struct LunoSparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.28
        var path = Path()
        for index in 0..<8 {
            let angle = Double(index) * .pi / 4 - .pi / 2
            let radius = index.isMultiple(of: 2) ? outer : inner
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
