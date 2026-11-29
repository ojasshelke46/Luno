import ApplicationServices
import Foundation

nonisolated enum SecureFieldLocator {
    struct Window: Sendable {
        let pid: pid_t
        let frame: CGRect
    }

    /// Only geometry and accessibility roles are read. An inaccessible, slow
    /// or truncated window tree costs screen context instead of exposing pixels.
    static func regions(in windows: [Window]) async -> [CGRect] {
        guard AXIsProcessTrusted() else { return windows.map(\.frame) }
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
        guard process > 0 else { return windows }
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
              let elements = roots as? [AXUIElement] else { return windows }
        var unchecked = windows
        var result: [CGRect] = []
        let deadline = ContinuousClock.now + .milliseconds(750)
        for root in elements {
            var stack = [root]
            var rootFrame: CGRect?
            var visited = Set<AXUIElement>()
            var complete = true
            while let node = stack.popLast() {
                if !visited.insert(node).inserted { continue }
                guard visited.count <= 3500, ContinuousClock.now < deadline, !Task.isCancelled else { complete = false; break }
                let keys = ["AXRole", "AXSubrole", "AXPosition", "AXSize", "AXChildren", "AXProtectedContent"]
                var raw: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(node, keys as CFArray, [], &raw) == .success,
                      let attrs = raw as? [AnyObject], attrs.count == keys.count,
                      let role = attrs[0] as? String else { complete = false; break }
                let rect = frame(position: attrs[2], size: attrs[3])
                if CFEqual(node, root) {
                    rootFrame = rect
                    if let rect, !windows.contains(where: { $0.intersects(rect) }) { break }
                }
                if role == "AXSecureTextField" || attrs[1] as? String == "AXSecureTextField" || attrs[5] as? Bool == true {
                    guard let rect, !rect.isEmpty else { complete = false; break }
                    result.append(rect)
                }
                let children = attrs[4] as? [AXUIElement]
                if ["AXGroup", "AXWebArea", "AXScrollArea"].contains(role), children?.isEmpty != false,
                   let rect, rect.width > 100, rect.height > 25 {
                    // WebKit can expose an empty hosting group on the first
                    // query while the web process is publishing its AX tree.
                    result.append(rect)
                }
                if let children { stack.append(contentsOf: children) }
                else if CFGetTypeID(attrs[4]) == AXValueGetTypeID() {
                    var error = AXError.success
                    if AXValueGetValue(attrs[4] as! AXValue, .axError, &error),
                       error != .attributeUnsupported && error != .noValue { complete = false; break }
                }
            }
            if complete, let rect = rootFrame {
                // A sheet/popup not covered by an inspected AX window stays masked.
                unchecked.removeAll { abs($0.minX - rect.minX) < 3 && abs($0.minY - rect.minY) < 3 &&
                    abs($0.width - rect.width) < 6 && abs($0.height - rect.height) < 6 }
            }
        }
        return result + unchecked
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
