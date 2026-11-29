import AppKit
import Testing
@testable import Luno

@MainActor
struct DictationInsertionTests {
    @Test func pasteRestoresRichRepresentationsAndMultipleItems() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        let rtf = Data("{\\rtf1 Original}".utf8)
        first.setData(rtf, forType: .rtf)
        first.setString("Original", forType: .string)
        second.setString("file:///fixture", forType: .fileURL)
        #expect(board.writeObjects([first, second]))
        try await DictationInsertion.insert("Dictated", using: board) { #expect(board.string(forType: .string) == "Dictated") }
        #expect(board.pasteboardItems?.count == 2)
        #expect(board.pasteboardItems?.first?.data(forType: .rtf) == rtf)
        #expect(board.pasteboardItems?.last?.string(forType: .fileURL) == "file:///fixture")
    }

    @Test func concurrentCopyWinsAndFocusFailureRestoresClipboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try await DictationInsertion.insert("Dictated", using: board) {
            board.clearContents()
            board.setString("New user copy", forType: .string)
        }
        #expect(board.string(forType: .string) == "New user copy")
        await #expect(throws: BrainFailure.self) {
            try await DictationInsertion.insert("Don't paste", using: board) { throw BrainFailure("Focus changed") }
        }
        #expect(board.string(forType: .string) == "New user copy")
    }

    @Test func cleanupRestoresSecretsOnlyWhenPlaceholdersSurvive() {
        let text = "i has code 482691 and 321987"
        let protected = CleanupTranscript(text)
        let request = LunoBrainRequest(userTranscript: protected.masked, screenCaptures: [], conversationHistory: [("prior", "history")],
                                       isDictationCleanup: true)
        #expect(!request.question.contains("482691") && !request.question.contains("321987"))
        #expect(request.conversationHistory.isEmpty && request.screenCaptures.isEmpty)
        #expect(protected.restore(request.question.replacingOccurrences(of: "i has", with: "I have")) == "I have code 482691 and 321987")
        #expect(protected.restore("Missing a marker.") == text)
        #expect(protected.restore(request.question + request.question) == text)
    }
}
