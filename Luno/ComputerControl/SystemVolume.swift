//
//  SystemVolume.swift
//  Luno
//
//  Output volume and mute of the current output device, through Core Audio.
//  Uses the device's virtual main volume (what the volume keys move), and
//  falls back to the left/right channels on devices without one.
//

import AudioToolbox
import CoreAudio
import Foundation

nonisolated enum SystemVolume {
    static func defaultOutputDevice() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    static func deviceName(_ device: AudioObjectID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "this output" }
        return name.takeRetainedValue() as String
    }

    private static func address(_ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private static func readFloat(_ device: AudioObjectID, _ propertyAddress: AudioObjectPropertyAddress) -> Float? {
        var propertyAddress = propertyAddress
        guard AudioObjectHasProperty(device, &propertyAddress) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &propertyAddress, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func writeFloat(_ device: AudioObjectID, _ propertyAddress: AudioObjectPropertyAddress, _ value: Float) -> Bool {
        var propertyAddress = propertyAddress
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &propertyAddress),
              AudioObjectIsPropertySettable(device, &propertyAddress, &settable) == noErr, settable.boolValue else { return false }
        var value = Float32(min(max(value, 0), 1))
        return AudioObjectSetPropertyData(device, &propertyAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    /// 0–1, or nil if the device has no software volume (some HDMI and USB outputs).
    static func volume(of device: AudioObjectID) -> Float? {
        if let main = readFloat(device, address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)) { return main }
        let channels = [1, 2].compactMap { readFloat(device, address(kAudioDevicePropertyVolumeScalar, element: $0)) }
        return channels.isEmpty ? nil : channels.reduce(0, +) / Float(channels.count)
    }

    static func setVolume(of device: AudioObjectID, to level: Float) -> Bool {
        if writeFloat(device, address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume), level) { return true }
        let results = [1, 2].map { writeFloat(device, address(kAudioDevicePropertyVolumeScalar, element: $0), level) }
        return results.contains(true)
    }

    static func isMuted(_ device: AudioObjectID) -> Bool? {
        var propertyAddress = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &propertyAddress) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &propertyAddress, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        var propertyAddress = address(kAudioDevicePropertyMute)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &propertyAddress),
              AudioObjectIsPropertySettable(device, &propertyAddress, &settable) == noErr, settable.boolValue else { return false }
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &propertyAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
