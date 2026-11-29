import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct WalkthroughTests {
    @Test func samplePacksDecodeAndMatchTheirRequests() throws {
        let packs = try LessonPackSamples.all.map { try LessonPack.decode(Data($0.json.utf8), id: $0.id) }
        #expect(packs.map(\.steps.count) == [9, 8, 8])
        #expect(packs.allSatisfy { pack in pack.steps.allSatisfy { !$0.check.isEmpty } })
        #expect(LessonPackLibrary.bestPack(matching: "walk me through setting up git", in: packs)?.id == "set-up-git")
        #expect(LessonPackLibrary.bestPack(matching: "teach me my first VS Code project", in: packs)?.id == "first-vs-code-project")
        #expect(LessonPackLibrary.bestPack(matching: "Google Sheets sikhao", in: packs)?.id == "google-sheets-basics")
        #expect(LessonPackLibrary.bestPack(matching: "walk me through making a podcast", in: packs) == nil)
    }

    @Test func libraryWritesSamplesOnceAndKeepsEdits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("luno-lessons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = LessonPackLibrary(directory: directory)
        library.reload()
        #expect(library.packs.count == 3)
        let gitFile = directory.appendingPathComponent("set-up-git.json")
        try Data(#"{"title":"My Git","goal":"g","steps":[{"instruction":"Do it","check":"Done"}]}"#.utf8).write(to: gitFile)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("broken.json"))
        library.reload()
        #expect(library.packs.first { $0.id == "set-up-git" }?.title == "My Git")
        #expect(library.loadProblems.count == 1)
    }

    @Test func commandsAreShortUtterancesOnly() {
        #expect(WalkthroughCommand.parse("Next.") == .next)
        #expect(WalkthroughCommand.parse("okay next step") == .next)
        #expect(WalkthroughCommand.parse("ho gaya") == .next)
        #expect(WalkthroughCommand.parse("Go back") == .back)
        #expect(WalkthroughCommand.parse("peeche") == .back)
        #expect(WalkthroughCommand.parse("Stop!") == .stop)
        #expect(WalkthroughCommand.parse("band karo") == .stop)
        #expect(WalkthroughCommand.parse("say that again") == .repeatStep)
        #expect(WalkthroughCommand.parse("Save guide") == .saveGuide)
        #expect(WalkthroughCommand.parse("what does the next button do") == nil)
        #expect(WalkthroughCommand.parse("how do I stop the server") == nil)
    }

    @Test func recognizesWalkthroughRequests() {
        #expect(WalkthroughRequest.isWalkthroughRequest("Walk me through setting up Git"))
        #expect(WalkthroughRequest.isWalkthroughRequest("show me step by step how to make a chart"))
        #expect(WalkthroughRequest.isWalkthroughRequest("Git sikhao"))
        #expect(!WalkthroughRequest.isWalkthroughRequest("where is the share button"))
    }

    @Test func checkVerdicts() {
        #expect(StepCheckVerdict.parse("DONE Terminal shows git version 2.39.").isDone)
        #expect(StepCheckVerdict.parse(" DONE — the prompt is visible") == StepCheckVerdict(isDone: true, observation: "the prompt is visible"))
        let notDone = StepCheckVerdict.parse("NOT_DONE: Terminal shows git: 'confg' is not a git command.")
        #expect(!notDone.isDone)
        #expect(notDone.observation == "Terminal shows git: 'confg' is not a git command")
        #expect(!StepCheckVerdict.parse("Not done, nothing changed").isDone)
    }

    @Test func plansParseFromTheCard() {
        let card = """
        ```json
        {"title": "Make a chart", "goal": "Chart the data.", "steps": [
          {"instruction": "Select A1:B4", "targetHint": "cell A1", "check": "A1:B4 is selected"},
          {"instruction": "Choose Insert ▸ Chart", "check": "A chart is visible"}]}
        ```
        """
        let plan = WalkthroughPrompts.parsePlan(card)
        #expect(plan?.title == "Make a chart")
        #expect(plan?.steps.count == 2)
        #expect(plan?.steps[1].targetHint == nil)
        #expect(WalkthroughPrompts.parsePlan("no json here") == nil)
    }

    @Test func promptsCarryTheStepAndItsCheck() throws {
        let pack = try LessonPack.decode(Data(LessonPackSamples.gitSetup.json.utf8), id: "set-up-git")
        let step = WalkthroughPrompts.step(pack: pack, stepIndex: 1, acknowledgePreviousStep: true, rephraseBecause: "git: command not found")
        #expect(step.contains("step 2 of 9") && step.contains("git --version") && step.contains("command not found"))
        let check = WalkthroughPrompts.check(pack: pack, stepIndex: 6)
        #expect(check.contains("Initialized empty Git repository") && check.contains("NOT_DONE"))
    }
}
