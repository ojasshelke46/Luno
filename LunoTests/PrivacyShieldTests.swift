import AppKit
import Testing
@testable import Luno

func privacyFixtureImage() throws -> ShieldedJPEG {
    let context = try #require(CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try #require(context.makeImage())
    return try PrivacyShield.protect(image, display: CGRect(x: 0, y: 0, width: 320, height: 240), secureFields: [])
}

struct PrivacyShieldTests {
    @Test(arguments: ["Login code 482691", "391 824", "1 9 2 5 8 4", "2345 6789 0123", "OTP: AZ19PQ", "६५४३२१", "4000 0000 0000 0002",
                      "378282246310005", "2345-6789-0123", "234567890123", "Password: correct horse",
                      "PWD=hunter2", "••••••••", "River9!glass", "Your OTP is 4821", "Verification code: 73915",
                      "+91 98765 43210", "4111-1111-1111-1111", "1234 5678 9012", "............", "*****", "One-time password is 88213"])
    func protectsSensitiveText(_ text: String) {
        #expect(SensitiveText.redacted(text) != text)
    }

    @Test(arguments: ["Open Settings", "Version 1.2", "Hello नमस्ते", "Pass the salt", "Figure 12", "© 2026 Apple Inc.", "Total ₹4999",
                      "Meeting at 09:41", "https://example.com/item?id=42&ref=a1b2", "ada@example.com", "Open...",
                      "Passwords", "Version 14.2.1 (23C71)", "=SUM(B2:B4)", "Invoice INV-2026-0042", "1,250,000"])
    func preservesOrdinaryText(_ text: String) {
        #expect(SensitiveText.redacted(text) == text)
    }

    @Test func mapsGlobalAXToRetinaCoordinatesAndClipsAtScreenEdges() {
        let display = CGRect(x: -100, y: 30, width: 100, height: 50)
        let local = PrivacyShield.imageRect(for: CGRect(x: -110, y: 35, width: 30, height: 15),
                                           display: display, pixels: CGSize(width: 200, height: 100))
        #expect(local == CGRect(x: 0, y: 60, width: 40, height: 30))
    }
}
