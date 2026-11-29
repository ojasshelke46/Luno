//
//  IdeaDeck.swift
//  Luno
//
//  Today's ideas as a stacked deck: swipe or use the arrows to move through
//  them, "See all" lists them. Each card: the app it came from, one line,
//  Do it, Not now, and "Never suggest this kind".
//

import SwiftUI

struct IdeaDeck: View {
    let ideas: [Idea]
    let doIt: (Idea) -> Void
    let dismiss: (Idea) -> Void
    let never: (Idea) -> Void
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var drag: CGFloat = 0
    @State private var showsAll = false

    static let appNames = ["gmail": "Gmail", "googlecalendar": "Calendar", "notion": "Notion", "github": "GitHub", "linear": "Linear", "luno": "Luno"]
    static let appIcons = ["gmail": "envelope", "googlecalendar": "calendar", "notion": "doc.text", "github": "chevron.left.forwardslash.chevron.right",
                           "linear": "checklist", "luno": "sparkle"]
    static let appColors: [String: Color] = ["gmail": LunoDS.Colors.errorRed, "googlecalendar": LunoDS.Colors.coderCyan, "notion": LunoDS.Colors.white,
                                             "github": LunoDS.Colors.browserPurple, "linear": LunoDS.Colors.lime, "luno": LunoDS.Colors.lunoYellow]

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack {
                Text("Today's ideas").lunoText(.title).foregroundStyle(palette.text)
                Spacer()
                if ideas.count > 1 {
                    LunoIconButton(systemImage: "chevron.left", help: "Previous idea", size: .small) { move(-1) }.disabled(index == 0)
                    Text("\(min(index + 1, ideas.count)) of \(ideas.count)").lunoText(.caption).monospacedDigit().foregroundStyle(palette.secondaryText)
                    LunoIconButton(systemImage: "chevron.right", help: "Next idea", size: .small) { move(1) }.disabled(index >= ideas.count - 1)
                }
                LunoButton(title: showsAll ? "Show deck" : "See all \(ideas.count)", size: .small) {
                    withAnimation(LunoDS.Motion.stateChange) { showsAll.toggle() }
                }
            }
            if showsAll {
                VStack(spacing: LunoDS.Spacing.sm) {
                    ForEach(Array(ideas.enumerated()), id: \.element.id) { position, idea in
                        card(idea).lunoStaggerIn(index: position)
                    }
                }
            } else {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(ideas.enumerated().reversed()), id: \.element.id) { position, idea in
                        let depth = position - index
                        if depth >= 0 && depth < 3 {
                            card(idea)
                                .offset(x: CGFloat(depth) * 8 + (depth == 0 ? drag : 0), y: CGFloat(depth) * 8)
                                .rotationEffect(.degrees(depth == 0 ? Double(drag / 30) : Double(depth) * 1.2))
                                .opacity(depth == 0 ? 1 - Double(min(abs(drag), 240) / 600) : 1)
                                .allowsHitTesting(depth == 0)
                                .gesture(depth == 0 ? swipe : nil)
                                .zIndex(Double(3 - depth))
                        }
                    }
                }
                .padding(.trailing, 16)
                .padding(.bottom, 16)
                .animation(reduceMotion ? LunoDS.Motion.reducedMotionFade : LunoDS.Motion.popIn, value: index)
            }
        }
        .onChange(of: ideas.count) { _, count in index = min(index, max(0, count - 1)) }
    }

    /// A quick flick is enough, not only a long drag.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { drag = $0.translation.width }
            .onEnded { value in
                let flick = value.predictedEndTranslation.width
                withAnimation(LunoDS.Motion.popIn) {
                    if value.translation.width < -80 || flick < -220 { move(1) }
                    else if value.translation.width > 80 || flick > 220 { move(-1) }
                    drag = 0
                }
            }
    }

    private func move(_ step: Int) {
        index = min(max(0, index + step), max(0, ideas.count - 1))
    }

    private func card(_ idea: Idea) -> some View {
        LunoCard(tab: Self.appColors[idea.app] ?? LunoDS.Colors.lunoYellow, padding: LunoDS.Spacing.sm) {
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoIconTile(systemImage: Self.appIcons[idea.app] ?? "sparkle", fill: Self.appColors[idea.app] ?? LunoDS.Colors.lunoYellow, size: 30)
                Text("From \(Self.appNames[idea.app] ?? idea.app.capitalized)").lunoText(.caption).foregroundStyle(palette.secondaryText)
                Spacer()
                Menu {
                    Button("Never suggest this kind") { never(idea) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button)
                    .buttonStyle(.luno(.icon, size: .small))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More")
            }
            Text(idea.text).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                .padding(.vertical, LunoDS.Spacing.xs)
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoButton(title: "Do it", systemImage: "sparkle", kind: .primary, size: .small) { doIt(idea) }
                LunoButton(title: "Not now", size: .small) { dismiss(idea) }
            }
        }
    }
}
