import AppKit
import SwiftUI

enum CardBlock: Equatable {
    case paragraph(String), heading(Int, String), code(String), quote(String)
    case table(headers: [String], rows: [[String]])

    static func tableCells(_ line: String) -> [String]? {
        var line = line.trimmingCharacters(in: .whitespaces)
        guard line.contains("|") else { return nil }
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") && !line.hasSuffix("\\|") { line.removeLast() }
        var fields: [String] = []
        var field = ""
        var escaped = false
        var inlineCode = false
        for character in line {
            if escaped {
                if character != "|" { field.append("\\") }
                field.append(character)
                escaped = false
            } else if character == "\\" { escaped = true }
            else if character == "`" { inlineCode.toggle(); field.append(character) }
            else if character == "|" && !inlineCode { fields.append(field); field = "" }
            else { field.append(character) }
        }
        if escaped { field.append("\\") }
        fields.append(field)
        return fields.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func parse(_ markdown: String) -> [Self] {
        let lines = markdown.components(separatedBy: .newlines)
        var blocks: [Self] = []
        var paragraph: [String] = []
        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if line.isEmpty { flushParagraph(); continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(line.prefix(3))
                var code: [String] = []
                while index < lines.count && !lines[index].hasPrefix(fence) {
                    code.append(lines[index]); index += 1
                }
                if index < lines.count { index += 1 }
                blocks.append(.code(code.joined(separator: "\n")))
            } else if let headers = tableCells(line), index < lines.count,
                      let separator = tableCells(lines[index]), separator.count == headers.count,
                      separator.allSatisfy({ cell in
                          let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                          return dashes.count >= 3 && dashes.allSatisfy { $0 == "-" }
                      }) {
                flushParagraph()
                index += 1
                var rows: [[String]] = []
                while index < lines.count, let cells = tableCells(lines[index]) {
                    rows.append(Array((cells + Array(repeating: "", count: headers.count)).prefix(headers.count)))
                    index += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
            } else {
                let level = line.prefix(while: { $0 == "#" }).count
                if (1...6).contains(level), line.dropFirst(level).first == " " {
                    flushParagraph()
                    blocks.append(.heading(level, String(line.dropFirst(level + 1))))
                } else if line.hasPrefix("> ") {
                    flushParagraph()
                    blocks.append(.quote(String(line.dropFirst(2))))
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                    paragraph.append("• " + line.dropFirst(2))
                } else {
                    paragraph.append(line)
                }
            }
        }
        flushParagraph()
        return blocks
    }

    static func needsCard(_ answer: String) -> Bool {
        if answer.count >= 320 || answer.split(whereSeparator: \.isWhitespace).count >= 55 { return true }
        if answer.contains("\n") {
            return answer.components(separatedBy: .newlines).filter { !$0.isEmpty }.count >= 3 ||
                parse(answer).contains { if case .paragraph = $0 { return false }; return true }
        }
        return false
    }
}

struct ResponseCard: Identifiable {
    let id = UUID()
    let question: String
    let blocks: [CardBlock]
    /// The answer as written, handed to a background agent on request.
    var markdown = ""
}

/// Renders a card's Markdown blocks (paragraphs, headings, quotes, code,
/// tables) in LunoDS. Used by response cards and chat messages.
struct CardBlocksView: View {
    let blocks: [CardBlock]
    @Environment(\.lunoPalette) private var palette

    private func inline(_ string: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: string, options: options)) ?? AttributedString(string))
    }

    @ViewBuilder private func blockView(_ block: CardBlock) -> some View {
        switch block {
        case .paragraph(let text): inline(text).lunoText(.body).foregroundStyle(palette.text)
        case .heading(let level, let text): inline(text).lunoText(level == 1 ? .title : .headline).foregroundStyle(palette.text)
        case .quote(let text):
            inline(text).lunoText(.body).italic().foregroundStyle(LunoDS.Colors.onAccent)
                .padding(LunoDS.Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lunoSurface(fill: LunoDS.Colors.lime, radius: LunoDS.Radius.button, border: 2, shadow: CGSize(width: 2, height: 3))
        case .code(let code):
            ScrollView(.horizontal) { Text(verbatim: code).font(LunoDS.codeFont()).foregroundStyle(palette.text).padding(LunoDS.Spacing.sm) }
                .lunoSurface(fill: palette.mutedFill, radius: LunoDS.Radius.button, border: 2, shadow: .zero)
        case .table(let headers, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    GridRow {
                        ForEach(headers.indices, id: \.self) { column in
                            inline(headers[column]).font(LunoDS.bodyFont(size: 13, weight: .bold)).foregroundStyle(palette.text)
                        }
                    }
                    Rectangle().fill(palette.line).frame(height: 2).gridCellUnsizedAxes(.horizontal)
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(headers.indices, id: \.self) { column in
                                inline(rows[row][column]).lunoText(.callout).monospacedDigit().foregroundStyle(palette.text)
                            }
                        }
                    }
                }
                .padding(LunoDS.Spacing.sm)
            }
            .lunoSurface(radius: LunoDS.Radius.button, border: 2, shadow: .zero)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            ForEach(blocks.indices, id: \.self) { index in
                blockView(blocks[index]).textSelection(.enabled)
            }
        }
    }
}

private struct CardContent: View {
    let card: ResponseCard
    let pinned: Bool
    let togglePin: () -> Void
    let dismiss: () -> Void
    let runAsAgent: (() -> Void)?
    let dragger: CardPanelDragger
    /// Double-clicking the open card's title forgets any spot the user chose and puts answers back beside the cursor.
    var followCursorAgain: (() -> Void)?
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(tab: pinned ? LunoDS.Colors.writerPink : LunoDS.Colors.lunoYellow) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                    Text(verbatim: card.question).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                        // The title is the visible grip; the whole card drags.
                        .onContinuousHover { phase in
                            if case .active = phase { NSCursor.openHand.set() } else { NSCursor.arrow.set() }
                        }
                        .onTapGesture(count: 2) { followCursorAgain?() }
                        .help(followCursorAgain == nil ? "Drag to move" : "Drag to move. Double-click to bring answers back beside the cursor")
                    Spacer(minLength: LunoDS.Spacing.xxs)
                    if let runAsAgent {
                        LunoIconButton(systemImage: "sparkles", help: "Hand this to a helper", size: .small, action: runAsAgent)
                            .accessibilityLabel("Run as agent")
                    }
                    LunoIconButton(systemImage: pinned ? "pin.fill" : "pin", help: pinned ? "Unpin response" : "Pin response", size: .small, action: togglePin)
                        .accessibilityLabel(pinned ? "Unpin response" : "Pin response")
                    LunoIconButton(systemImage: "xmark", help: "Close response", size: .small, action: dismiss)
                        .accessibilityLabel("Close response")
                }
                CardBlocksView(blocks: card.blocks)
            }
        }
        // A few points of slack so a click on a button is never read as a drag.
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in dragger.changed(translationSoFar: value.translation) }
            .onEnded { _ in dragger.ended() })
        .padding(.trailing, LunoDS.Shadow.small.width + 2)
        .padding(.bottom, LunoDS.Shadow.small.height + 2)
        .lunoThemed()
    }
}

/// One click-through desktop surrounds each panel. Only card rectangles receive
/// clicks. Each display's pinned answers share a scrollable stack.
final class ResponseCardController {
    private struct Item {
        let card: ResponseCard
        let screen: NSScreen
    }
    private var current: Item?
    private var currentPanel: NSPanel?
    private var pinned: [Item] = []
    private var stacks: [NSScreen: NSPanel] = [:]
    /// Where the user last dropped an answer card (top-left, global AppKit
    /// coordinates). Later answers open there instead of next to the cursor,
    /// for this app session.
    private(set) var userPlacedCardTopLeft: CGPoint?
    private var userPlacedStackTopLeft: [NSScreen: CGPoint] = [:]
    var currentCard: ResponseCard? { current?.card }
    /// Set by the manager: the card's sparkles button starts a background job.
    var onRunAsAgent: ((ResponseCard) -> Void)?
    var pinnedCards: [ResponseCard] { pinned.map(\.card) }

    func beginQuestion() {
        closeCurrent()
    }

    func show(question: String, markdown: String) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        show(Item(card: ResponseCard(question: question, blocks: CardBlock.parse(markdown), markdown: markdown), screen: screen), near: mouse)
    }

    private func closeCurrent() {
        currentPanel?.close()
        currentPanel = nil
        current = nil
        OverlayRegistry.shared.unregister("answer-card")
    }

    func togglePin(_ id: UUID) {
        if let current, current.card.id == id {
            pinned.append(current)
            closeCurrent()
            refreshStack(on: current.screen)
        } else if let index = pinned.firstIndex(where: { $0.card.id == id }) {
            let item = pinned.remove(at: index)
            refreshStack(on: item.screen)
            show(item, near: NSEvent.mouseLocation)
        }
    }

    func dismiss(_ id: UUID) {
        if current?.card.id == id { closeCurrent() }
        else if let index = pinned.firstIndex(where: { $0.card.id == id }) {
            let removed = pinned.remove(at: index)
            refreshStack(on: removed.screen)
        }
    }

    func closeAll() {
        closeCurrent()
        for panel in stacks.values { panel.close() }
        stacks.removeAll()
        pinned.removeAll()
        OverlayRegistry.shared.entries.filter { $0.kind == .pinnedCard }.forEach { OverlayRegistry.shared.unregister($0.id) }
    }

    private func content(for item: Item, pinned: Bool, dragger: CardPanelDragger) -> some View {
        CardContent(card: item.card, pinned: pinned,
                    togglePin: { [weak self] in self?.togglePin(item.card.id) },
                    dismiss: { [weak self] in self?.dismiss(item.card.id) },
                    runAsAgent: onRunAsAgent.map { handler in { handler(item.card) } },
                    dragger: dragger,
                    followCursorAgain: pinned ? nil : { [weak self] in self?.followCursorAgain() })
    }

    /// Forget the user's spot and put the open card back beside the pointer.
    func followCursorAgain() {
        userPlacedCardTopLeft = nil
        if let current { show(current, near: NSEvent.mouseLocation) }
    }

    private func show(_ item: Item, near mouse: CGPoint) {
        closeCurrent()
        current = item
        let area = item.screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(392, area.width)
        let dragger = CardPanelDragger()
        let content = content(for: item, pinned: false, dragger: dragger)
        let height = min(area.height, 350, NSHostingView(rootView: content.frame(width: width)).fittingSize.height.rounded(.up))
        var rect: CGRect
        if let topLeft = userPlacedCardTopLeft {
            // The user chose a spot: keep using it, wherever the cursor is.
            rect = CardPlacement.frame(topLeft: topLeft, size: CGSize(width: width, height: height),
                                       screens: NSScreen.screens.map(\.visibleFrame))
        } else {
            var horizontal = mouse.x + 18
            if horizontal + width > area.maxX { horizontal = mouse.x - width - 18 }
            rect = CGRect(x: max(area.minX, min(horizontal, area.maxX - width)),
                          y: max(area.minY, min(mouse.y - height - 12, area.maxY - height)),
                          width: width, height: height)
            if let stack = stacks[item.screen], stack.frame.intersects(rect) {
                rect.origin.x = max(area.minX, stack.frame.minX - width - 8)
            }
            // Off the drawings, the pointed target and the field being typed in: the
            // layout manager places it when it registers (12G part 5).
        }
        let panel = makePanel()
        panel.identifier = NSUserInterfaceItemIdentifier("LunoResponseCard")
        dragger.panel = panel
        dragger.onDrop = { [weak self] frame in self?.userPlacedCardTopLeft = CGPoint(x: frame.minX, y: frame.maxY) }
        present(ScrollView { content.lunoPopInOnAppear(anchor: .topLeading) }.scrollIndicators(.never), in: panel, frame: rect)
        currentPanel = panel
        OverlayRegistry.shared.register("answer-card", kind: .responseCard, owner: "answers", window: panel) { [weak self] in self?.closeCurrent() }
    }

    private func refreshStack(on screen: NSScreen) {
        let items = pinned.reversed().filter { $0.screen == screen }
        let stackID = "pinned-\(screen.localizedName)"
        guard !items.isEmpty else {
            stacks.removeValue(forKey: screen)?.close()
            OverlayRegistry.shared.unregister(stackID)
            return
        }
        // Pinned cards stay until closed, but Escape twice clears them too.
        OverlayRegistry.shared.register(stackID, kind: .pinnedCard, owner: "answers", window: nil) { [weak self] in
            guard let self else { return }
            self.pinned.removeAll { $0.screen == screen }
            self.stacks.removeValue(forKey: screen)?.close()
        }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(360, area.width)
        let dragger = CardPanelDragger()
        // A pile of stickers: each card a little offset and tilted.
        let stack = VStack(spacing: LunoDS.Spacing.sm) {
            ForEach(Array(items.enumerated()), id: \.element.card.id) { index, item in
                self.content(for: item, pinned: true, dragger: dragger)
                    .rotationEffect(.degrees(index.isMultiple(of: 2) ? -0.8 : 0.9))
                    .offset(x: index.isMultiple(of: 2) ? 0 : -6)
            }
        }
        .padding(LunoDS.Spacing.xs)
        .frame(width: width)
        let height = min(area.height, NSHostingView(rootView: stack).fittingSize.height.rounded(.up))
        let panel = stacks[screen] ?? makePanel()
        panel.identifier = NSUserInterfaceItemIdentifier("LunoPinnedCards")
        stacks[screen] = panel
        dragger.panel = panel
        dragger.onDrop = { [weak self] frame in self?.userPlacedStackTopLeft[screen] = CGPoint(x: frame.minX, y: frame.maxY) }
        let frame = userPlacedStackTopLeft[screen].map {
            CardPlacement.frame(topLeft: $0, size: CGSize(width: width, height: height), screens: NSScreen.screens.map(\.visibleFrame))
        } ?? CGRect(x: area.maxX - width, y: area.maxY - height, width: width, height: height)
        present(ScrollView { stack }, in: panel, frame: frame)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = WindowLayoutManager.level(for: .responseCard)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func present(_ view: some View, in panel: NSPanel, frame: CGRect) {
        panel.contentView = CardHostingView(rootView: AnyView(view))
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }
}


/// Not generic: Swift 6.3's optimizer crashes inlining a generic NSHostingView subclass's deinit in Release builds.
private final class CardHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Moves a borderless card panel with the mouse. SwiftUI's DragGesture reports
/// positions relative to the window, and the window itself is what moves, so
/// those values would chase their own tail; the drag reads the global mouse
/// position instead.
final class CardPanelDragger {
    weak var panel: NSWindow?
    var onDrop: ((CGRect) -> Void)?
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    var visibleScreenFrames: () -> [CGRect] = { NSScreen.screens.map(\.visibleFrame) }
    private var start: (mouse: CGPoint, origin: CGPoint)?

    /// `translationSoFar` is only read on the first change: the gesture reports
    /// once the mouse has already moved a few points, and the window has not moved
    /// yet, so subtracting it recovers where the press began and the card stays
    /// exactly under the pointer. SwiftUI's y axis points down; AppKit's points up.
    func changed(translationSoFar: CGSize = .zero) {
        guard let panel else { return }
        let mouse = mouseLocation()
        if start == nil {
            start = (CGPoint(x: mouse.x - translationSoFar.width, y: mouse.y + translationSoFar.height), panel.frame.origin)
        }
        guard let start else { return }
        NSCursor.closedHand.set()
        panel.setFrameOrigin(CardPlacement.dragged(origin: start.origin, from: start.mouse, to: mouse))
    }

    func ended() {
        start = nil
        guard let panel else { return }
        let settled = CardPlacement.keepReachable(panel.frame, screens: visibleScreenFrames())
        if settled != panel.frame { panel.setFrame(settled, display: true) }
        NSCursor.openHand.set()
        onDrop?(settled)
    }
}

/// Pure placement rules for cards the user moves by hand.
enum CardPlacement {
    /// The grip strip at the top of a card that must stay on some display, so a
    /// card dropped half off-screen can still be grabbed again.
    static let gripHeight: CGFloat = 36
    static let minimumVisibleWidth: CGFloat = 80

    static func dragged(origin: CGPoint, from startMouse: CGPoint, to mouse: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + mouse.x - startMouse.x, y: origin.y + mouse.y - startMouse.y)
    }

    /// The card as dropped when its grip is still on a display; otherwise moved
    /// the shortest way back onto the display it overlaps most (or the first).
    static func keepReachable(_ frame: CGRect, screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty else { return frame }
        let grip = CGRect(x: frame.minX, y: frame.maxY - gripHeight, width: frame.width, height: gripHeight)
        let gripReachable = screens.contains { screen in
            let overlap = screen.intersection(grip)
            return !overlap.isNull && overlap.width >= min(minimumVisibleWidth, frame.width) && overlap.height >= gripHeight - 1
        }
        if gripReachable { return frame }
        let target = screens.max { area(frame.intersection($0)) < area(frame.intersection($1)) } ?? screens[0]
        return clamp(frame, into: target)
    }

    /// A card of the given size whose top-left corner is at the remembered spot,
    /// kept inside the display that spot is on.
    static func frame(topLeft: CGPoint, size: CGSize, screens: [CGRect]) -> CGRect {
        let frame = CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        guard let screen = screens.first(where: { $0.insetBy(dx: -1, dy: -1).contains(topLeft) })
                ?? screens.max(by: { area(frame.intersection($0)) < area(frame.intersection($1)) }) else { return frame }
        return clamp(frame, into: screen)
    }

    private static func clamp(_ frame: CGRect, into screen: CGRect) -> CGRect {
        let width = min(frame.width, screen.width)
        let height = min(frame.height, screen.height)
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - height),
                      width: width, height: height)
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
}
