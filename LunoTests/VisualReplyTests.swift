import AppKit
import Testing
@testable import Luno

@MainActor
struct VisualReplyTests {
    @Test func everySplitPreservesAllDrawingTypesSpeechAndCard() {
        let body = "[DRAW:arrow:screen2:4,5:6,7][DRAW:circle:screen1:20,30:10,8][DRAW:box:screen1:1,2:3,4][DRAW:highlight:screen1:0,0:3,4][DRAW:label:screen2:1,2:यहाँ] Look [here]. [CARD]## Steps\n| A | B |"
        for boundary in body.indices {
            var parser = VisualReplyParser()
            let first = parser.append(String(body[..<boundary]))
            let next = parser.append(String(body[boundary...]))
            let drawings = first.drawings + next.drawings
            #expect(drawings.map(\.kind) == [.arrow, .circle, .box, .highlight, .label])
            #expect(drawings.first?.screenNumber == 2 && drawings.first?.end == CGPoint(x: 6, y: 7))
            #expect(drawings.last?.label == "यहाँ")
            #expect(first.speech + next.speech + parser.finish() == " Look [here]. ")
            #expect(parser.cardMarkdown == "## Steps\n| A | B |")
        }
    }

    @Test func emitsOnClosingBracketAndRecoversFromInvalidRecords() {
        var parser = VisualReplyParser()
        #expect(parser.append("[DRAW:arrow:screen1:4,4:8,8").drawings.isEmpty)
        #expect(parser.append("]").drawings.count == 1)
        for invalid in ["arrow:screen0:1,2:3,4", "oval:screen1:1,2:3,4", "box:screen1:1,2:1,4",
                        "label:screen1:1,2:", "arrow:screen1:-1,3:2,4", "arrow:screen1:2,3:2,3",
                        "label:screen1:1,2:" + String(repeating: "x", count: 400)] {
            let update = parser.append("[DRAW:" + invalid + "]Okay.")
            #expect(update.drawings.isEmpty && update.speech == "Okay.")
        }
        #expect(parser.append("Open [Settings](url). [DRAW:cut").speech == "Open [Settings](url). ")
        #expect(parser.finish().isEmpty)
    }

    @Test func routerKeepsCardOnlyTablesAndDiscardsPartialProviderVisuals() async throws {
        let router = LunoBrainRouter(providersInPriorityOrder: [
            VisualFixtureProvider(body: "[POINT:none][DRAW:arrow:screen1:1,1:9,9]Oops.[CARD]discard", fails: true),
            VisualFixtureProvider(body: "[POINT:none][CARD]| Mode |\n| --- |\n| Dark |", fails: false)
        ])
        var drawings: [DrawingInstruction] = []
        var speech = ""
        var cards: [String] = []
        var restarts = 0
        _ = try await router.streamReply(for: .init(userTranscript: "Compare", screenCaptures: [], conversationHistory: []),
            onDrawing: { drawings.append($0) }, onCard: { cards.append($0) }, onRestart: {
                drawings.removeAll()
                speech = ""
                restarts += 1
            }, onTextChunk: { speech += $0 })
        #expect(restarts == 1 && drawings.isEmpty && speech.isEmpty)
        #expect(cards == ["| Mode |\n| --- |\n| Dark |"])
    }

    @Test func scalesOnlyValidDrawingPixelsOnOffsetRetinaDisplay() throws {
        let capture = CompanionScreenCapture(protectedImage: try privacyFixtureImage(), label: "screen2", isCursorScreen: false,
            displayWidthInPoints: 640, displayHeightInPoints: 400, displayFrame: CGRect(x: -640, y: -100, width: 640, height: 400),
            screenshotWidthInPixels: 1280, screenshotHeightInPixels: 800)
        let drawing = try #require(DrawingInstruction("arrow:screen2:60,40:1260,700"))
        let mark = try #require(ScreenMark(drawing, capture: capture))
        #expect(mark.start == CGPoint(x: 30, y: 20) && mark.end == CGPoint(x: 630, y: 350))
        let outside = try #require(DrawingInstruction("circle:screen2:1,2:1280,799"))
        #expect(ScreenMark(outside, capture: capture) == nil)
    }

    @Test func cardSeparatesMixedMarkdownAndEscapedTableCells() {
        let markdown = "## Result\nTry **Dark**.\n\n| Mode | Detail |\n| :--- | ---: |\n| Dark | Black \\| gray |\n| Auto | `x|y` |\n\n```swift\nlet mode = 1\n```"
        #expect(CardBlock.parse(markdown) == [.heading(2, "Result"), .paragraph("Try **Dark**."),
            .table(headers: ["Mode", "Detail"], rows: [["Dark", "Black | gray"], ["Auto", "`x|y`"]]), .code("let mode = 1")])
        #expect(CardBlock.needsCard(markdown))
        #expect(CardBlock.needsCard(String(repeating: "Detailed. ", count: 40)))
        #expect(!CardBlock.needsCard("Open Appearance."))
    }

    @Test func inkExportKeepsEachDisplaysPageSize() throws {
        let pages = [(CGSize(width: 800, height: 600), [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 50)]),
                     (CGSize(width: 320, height: 240), [CGPoint(x: 12, y: 30)])]
        let data = try ScreenDrawingController.inkPDF(pages.map { ($0.0, [$0.1]) })
        let provider = try #require(CGDataProvider(data: data as CFData))
        let document = try #require(CGPDFDocument(provider))
        #expect(document.numberOfPages == 2)
        for (index, page) in pages.enumerated() {
            #expect(document.page(at: index + 1)?.getBoxRect(.mediaBox).size == page.0)
        }
    }
}

private struct VisualFixtureProvider: LLMProvider {
    let displayName = "Visual fixture"
    let body: String
    let fails: Bool
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(body)
            if fails { continuation.finish(throwing: BrainFailure("Fixture disconnect")) }
            else { continuation.finish() }
        }
    }
}
