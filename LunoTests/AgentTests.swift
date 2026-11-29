import Foundation
import Testing
@testable import Luno

@MainActor
struct AgentTests {
    @Test func triggerTakesTheTaskAfterLunoAgent() {
        #expect(AgentTrigger.task(in: "Luno agent, make a one page PDF comparing 3 laptops under 80k") == "make a one page PDF comparing 3 laptops under 80k")
        #expect(AgentTrigger.task(in: "Luna agent: book research on trains") == "book research on trains")
        #expect(AgentTrigger.task(in: "Agent, summarize this page") == "summarize this page")
        #expect(AgentTrigger.task(in: "hey Luno agent find flights") == "find flights")
        #expect(AgentTrigger.task(in: "what does a travel agent do") == nil)
        #expect(AgentTrigger.task(in: "Luno agent") == nil)
        #expect(AgentTrigger.refersToScreen("summarize this page"))
        #expect(!AgentTrigger.refersToScreen("make a one page PDF comparing 3 laptops under 80k"))
    }

    @Test func workspaceCreatesFoldersAndIndexesJobs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luno-agent-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = AgentWorkspace(root: root)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = workspace.newJobID(for: "Make a one page PDF comparing 3 laptops under 80k", now: now)
        #expect(id.hasSuffix("-pdf-comparing-3-laptops"))
        let record = AgentJobRecord(id: id, title: "Laptops", task: "compare laptops", status: .working, startedAt: now, finishedAt: nil, outputs: [], note: nil)
        let folder = try workspace.create(record)
        for name in ["output", "tmp", "report.md", "memory.md", "job.json"] {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        }
        #expect(workspace.newJobID(for: "Make a one page PDF comparing 3 laptops under 80k", now: now) == id + "-2")
        try Data("pdf".utf8).write(to: folder.appendingPathComponent("output/Laptops.pdf"))
        #expect(workspace.outputs(for: id).map(\.lastPathComponent) == ["Laptops.pdf"])
        workspace.markInterruptedJobs()
        #expect(workspace.records().first?.status == .stopped)
        let index = try String(contentsOf: root.appendingPathComponent("WORK.md"), encoding: .utf8)
        #expect(index.contains("[Laptops](\(id)/report.md)") && index.contains("stopped"))
    }

    @Test func instructionsCarryLunosRules() {
        let rules = AgentInstructions.developerInstructions(jobFolder: URL(fileURLWithPath: "/tmp/job"), locale: Locale(identifier: "en_IN"))
        #expect(rules.contains("Never invent facts"))
        #expect(rules.contains("before deleting") && rules.contains("sending any message") && rules.contains("spending money"))
        #expect(rules.contains("output/") && rules.contains("render_pdf") && rules.contains("INR"))
    }

    @Test func pathsCannotEscapeTheJobFolder() throws {
        let folder = URL(fileURLWithPath: "/tmp/luno-job")
        #expect(try AgentCenter.resolve("tmp/a.html", in: folder).path.hasSuffix("/luno-job/tmp/a.html"))
        #expect(throws: BrainFailure.self) { try AgentCenter.resolve("../other/x.pdf", in: folder) }
        #expect(throws: BrainFailure.self) { try AgentCenter.resolve("/etc/passwd", in: folder) }
        #expect(throws: BrainFailure.self) { try AgentCenter.resolve("", in: folder) }
    }

    @Test func answersMapToEachRequestKind() {
        func pending(_ method: String, _ kind: AgentCenter.NeedsYou.Kind, questions: [String] = []) -> AgentCenter.NeedsYou {
            AgentCenter.NeedsYou(requestID: .number(1), method: method, kind: kind, title: "", detail: "", options: ["Yes", "No"],
                                 questionIDs: questions, requestedPermissionsJSON: try? JSONSerialization.data(withJSONObject: ["network": ["enabled": true]]))
        }
        #expect(AgentCenter.response(to: pending("item/commandExecution/requestApproval", .approval), answer: .approve)["decision"] as? String == "accept")
        #expect(AgentCenter.response(to: pending("item/fileChange/requestApproval", .approval), answer: .decline)["decision"] as? String == "decline")
        let granted = AgentCenter.response(to: pending("item/permissions/requestApproval", .approval), answer: .approve)
        #expect((granted["permissions"] as? [String: Any])?["network"] != nil && granted["scope"] as? String == "turn")
        let denied = AgentCenter.response(to: pending("item/permissions/requestApproval", .approval), answer: .decline)
        #expect((denied["permissions"] as? [String: Any])?.isEmpty == true)
        let input = AgentCenter.response(to: pending("item/tool/requestUserInput", .question, questions: ["q1"]), answer: .text("Dell"))
        #expect(((input["answers"] as? [String: Any])?["q1"] as? [String: Any])?["answers"] as? [String] == ["Dell"])
        let declined = AgentCenter.response(to: pending("item/tool/call", .approval), answer: .decline)
        let text = ((declined["contentItems"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        #expect(text.contains("Declined") && declined["success"] as? Bool == true)
    }

    @Test func spokenLinesStaySpeakable() {
        #expect(AgentCenter.NeedsYou.firstSentence("Fetch https://example.com/prices.json now. Then more.") == "Fetch https://example.com/prices.json now.")
        let title = AgentCenter.title(for: "make a one page PDF comparing 3 laptops under 80k, please!")
        #expect(title.hasPrefix("Make a one page PDF") && title.hasSuffix("…") && title.count <= 56)
        #expect(AgentCenter.title(for: "compare laptops.") == "Compare laptops")
        #expect(AgentCenter.activity(for: ["type": "webSearch", "query": "laptops under 80000"]) == "Searching the web: laptops under 80000")
    }

    @Test func soundsAreOriginalWaveforms() {
        for sound in [AgentSound.launch, .done, .needsYou] {
            let wav = sound.wavData
            #expect(wav.prefix(4) == Data("RIFF".utf8) && wav.count > 10_000)
        }
    }
}
