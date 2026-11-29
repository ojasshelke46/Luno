import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// A registered shortcut consumes Space in the foreground app. The existing
/// modifier-only question shortcut keeps its listen-only event tap.
final class DictationHotkey {
    var changed: ((Bool) -> Void)?
    nonisolated(unsafe) private var registration: EventHotKeyRef?
    nonisolated(unsafe) private var handler: EventHandlerRef?

    func start() -> Bool {
        guard registration == nil else { return true }
        let types = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == 0x4c554e4f, identifier.id == 1 else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                let owner = Unmanaged<DictationHotkey>.fromOpaque(context).takeUnretainedValue()
                owner.changed?(GetEventKind(event) == UInt32(kEventHotKeyPressed))
            }
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let binding = LunoSettings.shared.dictateShortcut
        let result = RegisterEventHotKey(UInt32(binding.keyCode), binding.carbonModifiers,
            EventHotKeyID(signature: 0x4c554e4f, id: 1), GetApplicationEventTarget(), 0, &registration)
        if result != noErr { stop() }
        return result == noErr
    }

    func stop() {
        if let registration { UnregisterEventHotKey(registration); self.registration = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct DictationDestination {
    let pid: pid_t
    private let field: AXUIElement?

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        pid = app.processIdentifier
        field = Self.focusedField(pid)
    }

    private static func focusedField(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    var stillFocused: Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard let field else { return true }
        return Self.focusedField(pid).map { CFEqual($0, field) } ?? false
    }

    func paste() throws {
        guard stillFocused else { throw BrainFailure("Dictation stopped because the focused app or field changed.") }
        guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            throw BrainFailure("Allow Accessibility access to paste dictation.")
        }
        down.flags = [.maskCommand]
        up.flags = [.maskCommand]
        down.postToPid(pid)
        up.postToPid(pid)
    }
}

enum DictationInsertion {
    /// Read all representations before taking ownership, including rich text,
    /// images, file URLs and multiple items. A subsequent Copy wins the race.
    static func insert(_ text: String, using board: NSPasteboard = .general, paste: () throws -> Void) async throws {
        try Task.checkCancellation()
        let before = board.changeCount
        let saved = try (board.pasteboardItems ?? []).map { source in
            let copy = NSPasteboardItem()
            for type in source.types {
                guard let data = source.data(forType: type), copy.setData(data, forType: type) else {
                    throw BrainFailure("Could not preserve the clipboard.")
                }
            }
            return copy
        }
        guard board.changeCount == before else { throw BrainFailure("The clipboard changed during dictation.") }
        board.clearContents()
        var owned = board.changeCount
        defer {
            if board.changeCount == owned {
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved) }
            }
        }
        guard board.setString(text, forType: .string) else { throw BrainFailure("Could not put dictation on the clipboard.") }
        owned = board.changeCount
        try paste()
        // Cmd+V is delivered asynchronously; the target must read the board
        // before restoration. Keep this interval even if the turn is cancelled.
        await Task.detached { try? await Task.sleep(for: .milliseconds(500)) }.value
    }
}

/// Only placeholders leave the machine during cleanup. If an editor changes
/// or duplicates one, preserve the original dictation verbatim.
struct CleanupTranscript {
    let original: String
    let masked: String
    private let replacements: [(String, String)]

    init(_ text: String) {
        original = text
        let output = NSMutableString(string: text)
        func letters(_ hex: String) -> String {
            String(hex.compactMap { $0.hexDigitValue.map { Character(UnicodeScalar(65 + $0)!) } })
        }
        let prefix = "[PRIVATE_" + letters(UUID().uuidString) + "_"
        var replacements: [(String, String)] = []
        for (index, range) in SensitiveText.ranges(in: text).enumerated().reversed() {
            let marker = prefix + letters(String(index, radix: 16)) + "]"
            replacements.append((marker, (text as NSString).substring(with: range)))
            output.replaceCharacters(in: range, with: marker)
        }
        self.replacements = replacements
        masked = output as String
    }

    func restore(_ edited: String) -> String {
        var result = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { return original }
        for (marker, text) in replacements {
            guard result.components(separatedBy: marker).count == 2 else { return original }
            result = result.replacingOccurrences(of: marker, with: text)
        }
        return result
    }
}
