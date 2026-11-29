//
//  DisplayBrightness.swift
//  Luno
//
//  Screen brightness without clicking. Three routes, best first:
//  1. DisplayServices (the private framework the brightness keys use): exact
//     levels on built-in screens and Apple external displays.
//  2. DDC/CI over the display cable (Apple Silicon IOAVService): most other
//     external monitors. Some monitors ignore it; Luno says so.
//  3. The brightness keys, one press per ~6 %, when neither is available.
//  Private symbols are looked up at run time, so a missing one degrades to
//  the next route instead of crashing.
//

import AppKit
import CoreGraphics
import Foundation
import IOKit

@MainActor
enum DisplayBrightness {
    struct Outcome: Equatable {
        /// Displays changed, with their new level (0–1).
        var changed: [(name: String, level: Double)] = []
        /// Displays that didn't accept a brightness change.
        var uncontrollable: [String] = []
        var usedKeys = false

        static func == (lhs: Outcome, rhs: Outcome) -> Bool {
            lhs.changed.map(\.name) == rhs.changed.map(\.name) && lhs.changed.map(\.level) == rhs.changed.map(\.level)
                && lhs.uncontrollable == rhs.uncontrollable && lhs.usedKeys == rhs.usedKeys
        }
    }

    struct Display {
        let id: CGDirectDisplayID
        let name: String
        let isBuiltIn: Bool
    }

    static func displays() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            return Display(id: id, name: screen.localizedName, isBuiltIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    /// The level (0–1) DisplayServices reports, or nil if it can't read this display.
    static func level(of display: CGDirectDisplayID) -> Double? {
        DisplayServicesAPI.brightness(of: display).map(Double.init)
    }

    /// Applies `change` to every display, each by the best route it supports.
    static func apply(_ change: LevelChange) -> Outcome {
        var outcome = Outcome()
        var externalsNeedingDDC: [Display] = []
        for display in displays() {
            if let current = DisplayServicesAPI.brightness(of: display.id), DisplayServicesAPI.canChange(display.id) {
                let level = change.apply(to: Double(current))
                if DisplayServicesAPI.setBrightness(of: display.id, to: Float(level)) {
                    outcome.changed.append((display.name, level))
                    continue
                }
            }
            if display.isBuiltIn {
                // No DisplayServices: the keys still move the built-in screen.
                pressBrightnessKeys(for: change)
                outcome.usedKeys = true
                outcome.changed.append((display.name, -1))
            } else {
                externalsNeedingDDC.append(display)
            }
        }
        if !externalsNeedingDDC.isEmpty {
            let services = DDCDisplayControl.externalServices()
            // IOAVService doesn't say which screen it drives; with one
            // external display (the common case) the pairing is certain.
            if services.isEmpty {
                outcome.uncontrollable += externalsNeedingDDC.map(\.name)
            } else {
                var anySucceeded = false
                var reportedLevel = -1.0
                for service in services {
                    let current = DDCDisplayControl.readBrightness(service) ?? rememberedExternalLevel
                    let level = change.apply(to: current)
                    if DDCDisplayControl.writeBrightness(service, level: level) {
                        anySucceeded = true
                        reportedLevel = level
                        rememberedExternalLevel = level
                    }
                }
                if anySucceeded {
                    outcome.changed += externalsNeedingDDC.map { ($0.name, reportedLevel) }
                } else {
                    outcome.uncontrollable += externalsNeedingDDC.map(\.name)
                }
            }
        }
        return outcome
    }

    /// External monitors rarely answer brightness reads; the last level Luno set is the next best guess.
    private static var rememberedExternalLevel: Double {
        get { UserDefaults.standard.object(forKey: "externalDisplayBrightness") as? Double ?? 0.5 }
        set { UserDefaults.standard.set(newValue, forKey: "externalDisplayBrightness") }
    }

    /// Brightness keys move about 1/16 per press. For an absolute level the
    /// screen goes to the bottom first, since the current level is unknown.
    static func pressBrightnessKeys(for change: LevelChange) {
        let stepsPerFull = 16
        switch change {
        case .up: SystemKeys.press(.brightnessUp, times: 2)
        case .down: SystemKeys.press(.brightnessDown, times: 2)
        case .by(let points):
            let presses = Int((Double(abs(points)) / 100 * Double(stepsPerFull)).rounded())
            SystemKeys.press(points > 0 ? .brightnessUp : .brightnessDown, times: max(presses, 1))
        case .to(let percent):
            SystemKeys.press(.brightnessDown, times: stepsPerFull)
            SystemKeys.press(.brightnessUp, times: Int((Double(percent) / 100 * Double(stepsPerFull)).rounded()))
        }
    }
}

// MARK: - DisplayServices

private enum DisplayServicesAPI {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeBrightness = @convention(c) (CGDirectDisplayID) -> Bool

    nonisolated(unsafe) private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private static func symbol<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    static func brightness(of display: CGDirectDisplayID) -> Float? {
        guard let get = symbol("DisplayServicesGetBrightness", as: GetBrightness.self) else { return nil }
        var value: Float = 0
        return get(display, &value) == 0 ? value : nil
    }

    static func canChange(_ display: CGDirectDisplayID) -> Bool {
        guard let can = symbol("DisplayServicesCanChangeBrightness", as: CanChangeBrightness.self) else { return true }
        return can(display)
    }

    static func setBrightness(of display: CGDirectDisplayID, to level: Float) -> Bool {
        guard let set = symbol("DisplayServicesSetBrightness", as: SetBrightness.self) else { return false }
        return set(display, min(max(level, 0), 1)) == 0
    }
}

// MARK: - DDC/CI (Apple Silicon)

/// VESA DDC/CI "Set VCP feature" for luminance (VCP 0x10), sent to the
/// monitor at I²C address 0x37 through the display controller's AV service.
nonisolated enum DDCDisplayControl {
    static let monitorAddress: UInt32 = 0x37
    static let hostAddress: UInt32 = 0x51
    static let luminanceCode: UInt8 = 0x10

    /// The bytes after the host address: length, payload, checksum. The
    /// checksum XORs the destination (0x6E), the source (0x51) and every byte.
    static func packet(payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0x80 | UInt8(payload.count), ] + payload
        let checksum = bytes.reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 }
        bytes.append(checksum)
        return bytes
    }

    static func setLuminancePacket(value: UInt16) -> [UInt8] {
        packet(payload: [0x03, luminanceCode, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    static func getLuminancePacket() -> [UInt8] {
        packet(payload: [0x01, luminanceCode])
    }

    /// Current and maximum from a "Get VCP feature reply" (opcode 0x02).
    static func parseReply(_ reply: [UInt8]) -> (current: Int, maximum: Int)? {
        guard reply.count >= 8 else { return nil }
        for index in 0..<(reply.count - 7) where reply[index] == 0x02 && reply[index + 2] == luminanceCode {
            guard reply[index + 1] == 0x00 else { return nil }
            let maximum = Int(reply[index + 4]) << 8 | Int(reply[index + 5])
            let current = Int(reply[index + 6]) << 8 | Int(reply[index + 7])
            guard maximum > 0, current <= maximum else { return nil }
            return (current, maximum)
        }
        return nil
    }

    private typealias CreateService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias WriteI2C = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias ReadI2C = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static func symbol<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }  // RTLD_DEFAULT
        return unsafeBitCast(pointer, to: type)
    }

    /// AV services of external displays (empty on Intel Macs or with none attached).
    static func externalServices() -> [CFTypeRef] {
        guard let create = symbol("IOAVServiceCreateWithService", as: CreateService.self) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var services: [CFTypeRef] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard location == "External", let service = create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            services.append(service)
        }
        return services
    }

    static func writeBrightness(_ service: CFTypeRef, level: Double, maximum: Int = 100) -> Bool {
        guard let write = symbol("IOAVServiceWriteI2C", as: WriteI2C.self) else { return false }
        var bytes = setLuminancePacket(value: UInt16((level * Double(maximum)).rounded()))
        // Monitors drop the odd write; one retry after a short pause is enough in practice.
        for attempt in 0..<2 {
            if attempt > 0 { usleep(20_000) }
            if write(service, monitorAddress, hostAddress, &bytes, UInt32(bytes.count)) == kIOReturnSuccess { return true }
        }
        return false
    }

    static func readBrightness(_ service: CFTypeRef) -> Double? {
        guard let write = symbol("IOAVServiceWriteI2C", as: WriteI2C.self), let read = symbol("IOAVServiceReadI2C", as: ReadI2C.self) else { return nil }
        var request = getLuminancePacket()
        guard write(service, monitorAddress, hostAddress, &request, UInt32(request.count)) == kIOReturnSuccess else { return nil }
        // DDC/CI asks hosts to wait at least 40 ms before reading the reply.
        usleep(50_000)
        var reply = [UInt8](repeating: 0, count: 12)
        guard read(service, monitorAddress, 0, &reply, UInt32(reply.count)) == kIOReturnSuccess,
              let parsed = parseReply(reply) else { return nil }
        return Double(parsed.current) / Double(parsed.maximum)
    }
}

// MARK: - System keys (brightness, media)

/// The special keys on the top row, posted the way the keyboard sends them
/// (NSSystemDefined, subtype 8) and tagged as Luno's own input.
enum SystemKeys {
    /// NX_KEYTYPE_* values from IOKit's ev_keymap.h.
    enum Key: Int {
        case soundUp = 0, soundDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
        case play = 16, next = 17, previous = 18
    }

    static func press(_ key: Key, times: Int = 1) {
        for _ in 0..<max(times, 0) {
            post(key, down: true)
            post(key, down: false)
        }
    }

    private static func post(_ key: Key, down: Bool) {
        let state = down ? 0xA : 0xB
        let event = NSEvent.otherEvent(
            with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            subtype: 8, data1: (key.rawValue << 16) | (state << 8), data2: -1)
        guard let cgEvent = event?.cgEvent else { return }
        cgEvent.setIntegerValueField(.eventSourceUserData, value: ComputerController.eventTag)
        cgEvent.post(tap: .cghidEventTap)
    }
}
