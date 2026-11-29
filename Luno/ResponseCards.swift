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

private struct CardContent: View {
    let card: ResponseCard
    let pinned: Bool
    let togglePin: () -> Void
    let dismiss: () -> Void
    let runAsAgent: (() -> Void)?

    private func inline(_ string: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: string, options: options)) ?? AttributedString(string))
    }

    @ViewBuilder private func blockView(_ block: CardBlock) -> some View {
        switch block {
        case .paragraph(let text): inline(text).lineSpacing(3)
        case .heading(let level, let text): inline(text).font(level == 1 ? .title3.bold() : .headline)
        case .quote(let text):
            HStack { Rectangle().fill(.mint).frame(width: 3); inline(text).italic() }
        case .code(let code):
            ScrollView(.horizontal) { Text(verbatim: code).font(.system(.body, design: .monospaced)).padding(8) }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        case .table(let headers, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    GridRow {
                        ForEach(headers.indices, id: \.self) { column in inline(headers[column]).bold() }
                    }
                    Divider()
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(headers.indices, id: \.self) { column in inline(rows[row][column]) }
                        }
                    }
                }.padding(8)
            }.background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: card.question).font(.headline).lineLimit(2)
                Spacer(minLength: 4)
                if let runAsAgent {
                    Button(action: runAsAgent) { Image(systemName: "sparkles").frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .help("Hand this to a background agent").accessibilityLabel("Run as agent").pointerCursor()
                }
                Button(action: togglePin) { Image(systemName: pinned ? "pin.fill" : "pin").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .help(pinned ? "Unpin response" : "Pin response")
                    .accessibilityLabel(pinned ? "Unpin response" : "Pin response").pointerCursor()
                Button(action: dismiss) { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .help("Close response").accessibilityLabel("Close response").pointerCursor()
            }.buttonStyle(.borderless)
            Divider()
            ForEach(card.blocks.indices, id: \.self) { index in
                blockView(card.blocks[index]).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.28)))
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
    }

    private func content(for item: Item, pinned: Bool) -> some View {
        CardContent(card: item.card, pinned: pinned,
                    togglePin: { [weak self] in self?.togglePin(item.card.id) },
                    dismiss: { [weak self] in self?.dismiss(item.card.id) },
                    runAsAgent: onRunAsAgent.map { handler in { handler(item.card) } })
    }

    private func show(_ item: Item, near mouse: CGPoint) {
        closeCurrent()
        current = item
        let area = item.screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(392, area.width)
        let content = content(for: item, pinned: false)
        let height = min(area.height, 350, NSHostingView(rootView: content.frame(width: width)).fittingSize.height.rounded(.up))
        var horizontal = mouse.x + 18
        if horizontal + width > area.maxX { horizontal = mouse.x - width - 18 }
        var rect = CGRect(x: max(area.minX, min(horizontal, area.maxX - width)),
                          y: max(area.minY, min(mouse.y - height - 12, area.maxY - height)),
                          width: width, height: height)
        if let stack = stacks[item.screen], stack.frame.intersects(rect) {
            rect.origin.x = max(area.minX, stack.frame.minX - width - 8)
        }
        let panel = makePanel()
        panel.identifier = NSUserInterfaceItemIdentifier("LunoResponseCard")
        present(ScrollView { content }, in: panel, frame: rect)
        currentPanel = panel
    }

    private func refreshStack(on screen: NSScreen) {
        let items = pinned.reversed().filter { $0.screen == screen }
        guard !items.isEmpty else { stacks.removeValue(forKey: screen)?.close(); return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(360, area.width)
        let stack = VStack(spacing: 6) {
            ForEach(items, id: \.card.id) { item in self.content(for: item, pinned: true) }
        }.frame(width: width)
        let height = min(area.height, NSHostingView(rootView: stack).fittingSize.height.rounded(.up))
        let panel = stacks[screen] ?? makePanel()
        panel.identifier = NSUserInterfaceItemIdentifier("LunoPinnedCards")
        stacks[screen] = panel
        present(ScrollView { stack }, in: panel,
                frame: CGRect(x: area.maxX - width, y: area.maxY - height, width: width, height: height))
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func present(_ view: some View, in panel: NSPanel, frame: CGRect) {
        panel.contentView = CardHostingView(rootView: view)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }
}


private final class CardHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
