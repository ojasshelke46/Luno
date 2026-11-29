import CoreGraphics
import Foundation
import Testing
@testable import Luno

struct PointSnappingTests {
    private func element(_ text: String, _ frame: CGRect, role: String? = "AXButton") -> PointingCandidate {
        PointingCandidate(source: .accessibility, frame: frame, role: role, texts: [text])
    }

    private func word(_ text: String, _ frame: CGRect) -> PointingCandidate {
        PointingCandidate(source: .textRecognition, frame: frame, role: nil, texts: [text])
    }

    @Test func snapsToTheMatchingButtonNotTheNearestOne() {
        let comment = element("Comment", CGRect(x: 900, y: 10, width: 80, height: 30))
        let share = element("Share", CGRect(x: 1000, y: 10, width: 70, height: 30))
        let result = PointSnapper.snap(rawPoint: CGPoint(x: 985, y: 40), label: "Share button", candidates: [comment, share])
        #expect(result.matchedCandidate == share)
        #expect(result.snappedPoint == CGPoint(x: 1035, y: 25))
    }

    @Test func keepsTheRawPointWhenNothingMatches() {
        let raw = CGPoint(x: 100, y: 100)
        let result = PointSnapper.snap(rawPoint: raw, label: "Export", candidates: [element("Share", CGRect(x: 90, y: 90, width: 40, height: 20))])
        #expect(!result.didSnap)
        #expect(result.snappedPoint == raw)
    }

    @Test func ignoresMatchesOutsideTheRadius() {
        let far = element("Share", CGRect(x: 400, y: 100, width: 60, height: 24))
        let result = PointSnapper.snap(rawPoint: CGPoint(x: 100, y: 100), label: "Share", candidates: [far], radius: 80)
        #expect(!result.didSnap)
    }

    @Test func recognizedWordWorksWithoutAccessibility() {
        let line = word("File Edit View Share Help", CGRect(x: 0, y: 0, width: 400, height: 20))
        let share = word("Share", CGRect(x: 260, y: 0, width: 50, height: 20))
        let result = PointSnapper.snap(rawPoint: CGPoint(x: 240, y: 30), label: "Share", candidates: [line, share])
        #expect(result.matchedCandidate == share)
    }

    @Test func accessibilityFrameBeatsItsOwnTextBox() {
        let button = element("Share", CGRect(x: 100, y: 100, width: 90, height: 32))
        let text = word("Share", CGRect(x: 122, y: 108, width: 46, height: 16))
        let result = PointSnapper.snap(rawPoint: CGPoint(x: 150, y: 150), label: "Share", candidates: [text, button])
        #expect(result.matchedCandidate == button)
    }

    @Test func roleOnlyLabelPicksTheClosestMatchingRole() {
        let search = element("", CGRect(x: 600, y: 50, width: 200, height: 28), role: "AXSearchField")
        let button = element("Go", CGRect(x: 560, y: 50, width: 30, height: 28))
        let result = PointSnapper.snap(rawPoint: CGPoint(x: 580, y: 64), label: "search field", candidates: [button, search])
        #expect(result.matchedCandidate == search)
    }

    @Test(arguments: [("Downloads folder", "Downloads"), ("Wi-Fi", "Wi‑Fi"), ("Bluetooth settings", "Bluetooth"), ("Notifcations", "Notifications")])
    func toleratesDescriptorsPunctuationAndTypos(_ label: String, _ text: String) {
        let target = element(text, CGRect(x: 10, y: 10, width: 120, height: 24), role: "AXRow")
        #expect(PointSnapper.snap(rawPoint: CGPoint(x: 30, y: 50), label: label, candidates: [target]).didSnap)
    }

    @Test func skipsContainersThatHappenToShareTheLabel() {
        let window = element("Share", CGRect(x: 0, y: 0, width: 1200, height: 800), role: "AXWindow")
        #expect(!PointSnapper.snap(rawPoint: CGPoint(x: 50, y: 50), label: "Share", candidates: [window]).didSnap)
    }

    @Test func visionBoxesConvertToTopLeftPoints() {
        let frame = ScreenTextLocator.frame(forNormalizedBox: CGRect(x: 0.5, y: 0.75, width: 0.25, height: 0.25),
                                            in: CGRect(x: 100, y: 200, width: 400, height: 100))
        #expect(frame == CGRect(x: 300, y: 200, width: 100, height: 25))
    }
}
