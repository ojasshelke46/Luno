//
//  AccessibilityElementLocator.swift
//  Luno
//
//  Reads the Accessibility elements (role, title, description, value,
//  frame) of one app inside a screen rectangle, for pointing snap. Read
//  only: it never performs actions or sets values. Nothing it reads leaves
//  the Mac.
//
//  Accessibility calls are synchronous IPC into the other app and can be
//  slow, so this is nonisolated and runs off the main actor, with a node
//  limit, a time budget and a short per-call messaging timeout.
//

import ApplicationServices
import CoreGraphics
import Foundation

nonisolated enum AccessibilityElementLocator {
    /// Elements of `processID` whose frames intersect `searchRect`. Frames
    /// are global Core Graphics coordinates (points, top-left origin of the
    /// main display). Subtrees whose frame misses the rectangle are skipped.
    static func candidates(
        in searchRect: CGRect,
        processID: pid_t,
        hitTestPoint: CGPoint? = nil,
        maximumElementCount: Int = 2500,
        timeBudget: Duration = .milliseconds(250)
    ) -> [PointingCandidate] {
        guard AXIsProcessTrusted() else { return [] }
        let deadline = ContinuousClock.now + timeBudget
        let application = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(application, 0.1)

        var roots: [AXUIElement] = []
        // The deepest element under the point first, so a large window tree
        // can't use up the budget before reaching it.
        if let hitTestPoint {
            var hitElement: AXUIElement?
            if AXUIElementCopyElementAtPosition(application, Float(hitTestPoint.x), Float(hitTestPoint.y), &hitElement) == .success,
               let hitElement {
                roots.append(contentsOf: ancestors(of: hitElement, limit: 3).reversed())
                roots.append(hitElement)
            }
        }
        if let menuBar = elementAttribute(application, "AXMenuBar") { roots.append(menuBar) }
        roots.append(contentsOf: elementArrayAttribute(application, "AXWindows"))

        var candidates: [PointingCandidate] = []
        var visitedElements = VisitedElementSet()
        var stack = roots.reversed().map { (element: $0, depth: 0) }
        var visitedCount = 0
        while let (element, depth) = stack.popLast() {
            guard visitedCount < maximumElementCount, ContinuousClock.now < deadline else { break }
            guard visitedElements.insert(element) else { continue }
            visitedCount += 1

            let attributes = readAttributes(of: element)
            if let frame = attributes.frame {
                // Prune: a control can't be inside a container that misses the rect.
                // Zero-size containers (some groups) don't prove anything.
                if frame.width > 0, frame.height > 0, !frame.intersects(searchRect) { continue }
                if frame.intersects(searchRect), frame.width > 0, frame.height > 0,
                   !attributes.texts.isEmpty || interactiveRoles.contains(attributes.role ?? "") {
                    candidates.append(PointingCandidate(source: .accessibility, frame: frame, role: attributes.role, texts: attributes.texts))
                }
            }
            guard depth < 40 else { continue }
            for child in attributes.children.reversed() {
                stack.append((child, depth + 1))
            }
        }
        return candidates
    }

    // MARK: - Attribute reading

    private struct ElementAttributes {
        var role: String?
        var texts: [String] = []
        var frame: CGRect?
        var children: [AXUIElement] = []
    }

    private static let attributeNames = ["AXRole", "AXTitle", "AXDescription", "AXValue", "AXHelp", "AXPlaceholderValue", "AXPosition", "AXSize", "AXChildren"]

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXTextField", "AXSearchField",
        "AXTextArea", "AXComboBox", "AXSlider", "AXLink", "AXMenuBarItem", "AXMenuItem", "AXDisclosureTriangle", "AXTab",
    ]

    /// One IPC round trip for all attributes instead of nine.
    private static func readAttributes(of element: AXUIElement) -> ElementAttributes {
        var rawValues: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributeNames as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &rawValues) == .success,
              let values = rawValues as? [AnyObject], values.count == attributeNames.count else {
            return ElementAttributes()
        }
        var attributes = ElementAttributes()
        attributes.role = values[0] as? String
        for textValue in values[1...5] {
            // AXValue of a text area can be a whole document; only short
            // strings can be a control's label.
            guard let text = textValue as? String else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.count <= 120, !attributes.texts.contains(trimmed) { attributes.texts.append(trimmed) }
        }
        if let position = axValue(values[6], as: CGPoint.self, type: .cgPoint),
           let size = axValue(values[7], as: CGSize.self, type: .cgSize) {
            attributes.frame = CGRect(origin: position, size: size)
        }
        if let children = values[8] as? [AnyObject] {
            attributes.children = children.compactMap { child in
                CFGetTypeID(child) == AXUIElementGetTypeID() ? (child as! AXUIElement) : nil
            }
        }
        return attributes
    }

    private static func axValue<Value>(_ object: AnyObject, as _: Value.Type, type: AXValueType) -> Value? {
        guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
        let value = object as! AXValue
        guard AXValueGetType(value) == type else { return nil }
        return withUnsafeTemporaryAllocation(of: Value.self, capacity: 1) { buffer in
            guard let baseAddress = buffer.baseAddress, AXValueGetValue(value, type, baseAddress) else { return nil }
            return baseAddress.pointee
        }
    }

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func elementArrayAttribute(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let array = value as? [AnyObject] else { return [] }
        return array.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }

    private static func ancestors(of element: AXUIElement, limit: Int) -> [AXUIElement] {
        var result: [AXUIElement] = []
        var current = element
        while result.count < limit, let parent = elementAttribute(current, "AXParent") {
            result.append(parent)
            current = parent
        }
        return result
    }

    /// AXUIElement has no Swift Hashable; CF hashing and equality identify
    /// the same element reached by two paths.
    private struct VisitedElementSet {
        private var elementsByHash: [CFHashCode: [AXUIElement]] = [:]

        mutating func insert(_ element: AXUIElement) -> Bool {
            let hash = CFHash(element)
            if elementsByHash[hash, default: []].contains(where: { CFEqual($0, element) }) { return false }
            elementsByHash[hash, default: []].append(element)
            return true
        }
    }
}
