import ApplicationServices
import Foundation

nonisolated enum SecureFieldLocator {
    struct Window: Sendable {
        let pid: pid_t
        let frame: CGRect
    }

    /// Only geometry and accessibility roles are read. Returns the secure
    /// fields found. A window whose tree is slow, lazy or truncated is not
    /// masked wholesale: that made Electron apps, System Settings and much of
    /// Chrome unreadable. A secure field there still shows bullets, which the
    /// OCR pass in `PrivacyShield` blurs.
    static func regions(in windows: [Window]) async -> [CGRect] {
        guard AXIsProcessTrusted() else { return [] }
        let grouped = Dictionary(grouping: windows, by: \.pid)
        return await withTaskGroup(of: [CGRect].self) { group in
            for (pid, owned) in grouped {
                group.addTask { inspect(process: pid, windows: owned.map(\.frame)) }
            }
            var result: [CGRect] = []
            for await regions in group { result.append(contentsOf: regions) }
            return result
        }
    }

    private static func inspect(process: pid_t, windows: [CGRect]) -> [CGRect] {
        guard process > 0 else { return [] }
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 0.12)
        // Chromium-based apps expose their web accessibility tree lazily.
        // Request manual accessibility where the app advertises support.
        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(app, "AXManualAccessibility" as CFString, &settable) == .success, settable.boolValue {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        var roots: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &roots) == .success,
              let elements = roots as? [AXUIElement] else { return [] }
        var result: [CGRect] = []
        let deadline = ContinuousClock.now + .milliseconds(750)
        for root in elements {
            var stack = [root]
            var visited = Set<AXUIElement>()
            while let node = stack.popLast() {
                if !visited.insert(node).inserted { continue }
                guard visited.count <= 6000, ContinuousClock.now < deadline, !Task.isCancelled else { break }
                let keys = ["AXRole", "AXSubrole", "AXPosition", "AXSize", "AXChildren", "AXProtectedContent"]
                var raw: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &raw) == .success,
                      let attrs = raw as? [AnyObject], attrs.count == keys.count,
                      let role = attrs[0] as? String else { continue }
                let rect = frame(position: attrs[2], size: attrs[3])
                if CFEqual(node, root), let rect, !windows.contains(where: { $0.intersects(rect) }) { break }
                if role == "AXSecureTextField" || attrs[1] as? String == "AXSecureTextField" || attrs[5] as? Bool == true,
                   let rect, !rect.isEmpty {
                    result.append(rect)
                }
                if let children = attrs[4] as? [AXUIElement] { stack.append(contentsOf: children) }
            }
        }
        return result
    }

    private static func frame(position: AnyObject, size: AnyObject) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}
