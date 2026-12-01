//
//  PlannerEval.swift
//  Prompt 12G part 4: runs tests/planner_eval.json through the ResponsePlanner
//  and reports accuracy (a case passes when the planned set of modalities
//  equals the expected set exactly). Target: 90% or better.
//
//    scripts/test-planner.sh             the planner
//    scripts/test-planner.sh --baseline  what the code chose before it (for the report)
//
import Foundation
/// Before 12G part 4: tool lanes by intent, walkthroughs by phrase, drawing only when the
/// words asked for it (DrawingRequest), pointing only for a "point" intent. Cards and
/// pointing were otherwise left to the model, so code never chose them.
func baseline(_ utterance: String) -> Set<ResponseModality> {
  let intent = IntentRouter.classify(utterance)
  switch intent {
  case .systemSetting, .appTask, .message, .browserTask: return [.action]
  case .job, .makeFile: return [.agent]
  default: break
  }
  if WalkthroughRequest.isWalkthroughRequest(utterance) { return [.walkthrough] }
  var chosen: Set<ResponseModality> = [.voice]
  if DrawingRequest.wantsDrawing(utterance) { chosen.insert(.draw) }
  if case .point = intent, !chosen.contains(.draw) { chosen.insert(.point) }
  return chosen
}

@main struct PlannerEval { static func main() {
let useBaseline = CommandLine.arguments.contains("--baseline")
let data = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "tests/planner_eval.json"))) as! [String: Any]
var right = 0, total = 0, allRight = 0, all = 0
for key in ["cases", "held_out"] { right = 0; total = 0; print("== " + key)
for case let item as [String: Any] in data[key] as! [Any] {
  total += 1
  let utterance = item["utterance"] as! String
  let plan = ResponsePlanner.plan(utterance, screen: ScreenKind(rawValue: item["screen"] as! String)!)
  let chosen = useBaseline ? baseline(utterance) : plan.modalities
  let expected = Set((item["expected"] as! [String]).compactMap(ResponseModality.init(rawValue:)))
  if chosen == expected { right += 1 } else { print("MISS  \(utterance) [\(item["screen"]!)] expected \(expected.sorted().map(\.rawValue)) got \(useBaseline ? chosen.sorted().map(\.rawValue).joined(separator: "+") : plan.summary)") }
}
print(String(format: "%@: %d/%d (%.1f%%)", key, right, total, Double(right) / Double(total) * 100)); allRight += right; all += total }
print(String(format: "overall: %d/%d (%.1f%%)", allRight, all, Double(allRight) / Double(all) * 100))
exit(useBaseline || Double(allRight) / Double(all) >= 0.9 ? 0 : 1)
}}
