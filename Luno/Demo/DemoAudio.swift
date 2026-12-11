//
//  DemoAudio.swift
//  Luno
//
//  Demo Day sound: one AVAudioEngine with three buses (voice, effects,
//  music) under one master volume. Every effect and the music are read into
//  memory at prewarm, so nothing touches the disk or network during the run.
//  The music ducks under the voice (150 ms down, 400 ms back up). The
//  output device is chosen in the menu and remembered.
//

import AVFoundation
import AudioToolbox
import Combine
import CoreAudio
import Foundation

nonisolated enum DemoMix {
    static func gain(decibels: Double) -> Float { Float(pow(10, decibels / 20)) }

    /// One step of a ramp towards `target`: `seconds` is how long the whole move takes.
    static func step(_ current: Float, towards target: Float, elapsed: Double, seconds: Double) -> Float {
        guard seconds > 0 else { return target }
        let fraction = Float(min(1, elapsed / seconds))
        return current + (target - current) * fraction
    }
}

@MainActor
final class DemoAudio: ObservableObject {
    struct Levels {
        var master: Float = 0.9, voice: Float = 1, music: Float = 0.32, sfx: Float = 0.75
        var duckDecibels = -12.0, duckAttack = 0.15, duckRelease = 0.4
    }

    /// Output level 0…1, read by the blob each frame. Not published: it changes 60 times a second.
    private(set) var meter: Float = 0
    /// The same level for the Sound Check meter, published 10 times a second.
    @Published private(set) var displayMeter: Float = 0
    private var meterTicks = 0
    @Published private(set) var loadedSounds: [String] = []
    var levels = Levels() { didSet { applyBusVolumes() } }

    private let engine = AVAudioEngine()
    private let voiceBus = AVAudioMixerNode()
    private let sfxBus = AVAudioMixerNode()
    private let musicBus = AVAudioMixerNode()
    private let voiceNode = AVAudioPlayerNode()
    private var sfxNodes: [(player: AVAudioPlayerNode, speed: AVAudioUnitVarispeed)] = []
    private var nextSFX = 0
    private let musicNode = AVAudioPlayerNode()
    private let loopNode = AVAudioPlayerNode()
    private let rollNode = AVAudioPlayerNode()
    private let mono48 = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let mono24 = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!

    private(set) var buffers: [String: AVAudioPCMBuffer] = [:]
    private var rampTask: Task<Void, Never>?
    /// The music's own level apart from ducking: 0 (faded out) to 1.
    private var musicFade: Float = 0
    private var musicFadeTarget: Float = 0
    private var musicFadeSeconds = 2.0
    /// A beat's own extra duck (the roast's -18 dB), on top of the voice duck.
    private var beatDuckDecibels: Double?
    private var duck: Float = 1
    private var voicePlaying = false
    private var voiceGeneration = 0
    private var voiceFinished: (() -> Void)?

    init() {
        engine.attach(voiceBus); engine.attach(sfxBus); engine.attach(musicBus)
        engine.connect(voiceBus, to: engine.mainMixerNode, format: nil)
        engine.connect(sfxBus, to: engine.mainMixerNode, format: nil)
        engine.connect(musicBus, to: engine.mainMixerNode, format: nil)
        engine.attach(voiceNode)
        engine.connect(voiceNode, to: voiceBus, format: mono24)
        for _ in 0..<8 {
            let player = AVAudioPlayerNode(), speed = AVAudioUnitVarispeed()
            engine.attach(player); engine.attach(speed)
            engine.connect(player, to: speed, format: mono48)
            engine.connect(speed, to: sfxBus, format: mono48)
            sfxNodes.append((player, speed))
        }
        for node in [musicNode, rollNode] {
            engine.attach(node)
            engine.connect(node, to: musicBus, format: mono48)
        }
        engine.attach(loopNode)
        engine.connect(loopNode, to: sfxBus, format: mono48)
        Self.installMeterTap(on: engine.mainMixerNode) { [weak self] peak in
            Task { @MainActor in
                guard let self else { return }
                self.meter = max(peak, self.meter)
            }
        }
        applyBusVolumes()
    }

    /// The tap runs on the audio thread, so its closure is built here, outside the main actor
    /// (a closure written in main-actor code traps when Core Audio calls it).
    nonisolated private static func installMeterTap(on mixer: AVAudioMixerNode, report: @escaping @Sendable (Float) -> Void) {
        mixer.installTap(onBus: 0, bufferSize: 2_048, format: nil) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            var peak: Float = 0
            for index in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channel[index])) }
            report(peak)
        }
    }

    // MARK: Loading

    /// Reads every .wav in demo/sfx and demo/music into memory (48 kHz mono). Returns names that failed.
    @discardableResult
    func preload(folder: URL) -> [String] {
        var failed: [String] = []
        for sub in ["sfx", "music"] {
            let directory = folder.appendingPathComponent(sub, isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension.lowercased() == "wav" {
                let name = file.deletingPathExtension().lastPathComponent
                if let buffer = Self.read(file, as: mono48) { buffers[name] = buffer } else { failed.append(name) }
            }
        }
        loadedSounds = buffers.keys.sorted()
        return failed
    }

    static func read(_ url: URL, as format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil else { return nil }
        if source.format == format { return source }
        guard let converter = AVAudioConverter(from: source.format, to: format) else { return nil }
        let capacity = AVAudioFrameCount(Double(source.frameLength) * format.sampleRate / source.format.sampleRate) + 512
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        // Called synchronously inside `convert`; typed @Sendable only because AVFAudio can't promise that.
        nonisolated final class OneBuffer: @unchecked Sendable { var buffer: AVAudioPCMBuffer?; init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer } }
        let pending = OneBuffer(source)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard let next = pending.buffer else { status.pointee = .endOfStream; return nil }
            pending.buffer = nil
            status.pointee = .haveData
            return next
        }
        return error == nil ? output : nil
    }

    // MARK: Engine

    func start() throws {
        if engine.isRunning { return }
        engine.prepare()
        try engine.start()
        startRamps()
    }

    func stop() {
        rampTask?.cancel()
        rampTask = nil
        for node in [voiceNode, musicNode, loopNode, rollNode] + sfxNodes.map(\.player) { node.stop() }
        engine.stop()
        musicFade = 0
        musicFadeTarget = 0
    }

    private func applyBusVolumes() {
        engine.mainMixerNode.outputVolume = levels.master
        voiceBus.outputVolume = levels.voice
        sfxBus.outputVolume = levels.sfx
        musicBus.outputVolume = levels.music * musicFade * duck
    }

    /// 60 times a second: the music's fade and duck move towards their targets.
    private func startRamps() {
        rampTask?.cancel()
        rampTask = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self else { return }
                let now = ContinuousClock.now
                let elapsed = Double((now - last).components.attoseconds) / 1e18 + Double((now - last).components.seconds)
                last = now
                let duckTarget = DemoMix.gain(decibels: (voicePlaying ? levels.duckDecibels : 0) + (beatDuckDecibels ?? 0))
                duck = DemoMix.step(duck, towards: duckTarget, elapsed: elapsed, seconds: duckTarget < duck ? levels.duckAttack : levels.duckRelease)
                musicFade = DemoMix.step(musicFade, towards: musicFadeTarget, elapsed: elapsed, seconds: musicFadeSeconds)
                musicBus.outputVolume = levels.music * musicFade * duck
                meter *= 0.92
                meterTicks += 1
                if meterTicks % 6 == 0 { displayMeter = meter }
            }
        }
    }

    // MARK: Effects

    /// Plays an effect; `pitchSteps` raises it a semitone-ish per step (the stacked email cards).
    func play(_ name: String, pitchSteps: Double = 0, gain: Float = 1) {
        guard let buffer = buffers[name], engine.isRunning, !sfxNodes.isEmpty else { return }
        let node = sfxNodes[nextSFX]
        nextSFX = (nextSFX + 1) % sfxNodes.count
        node.player.stop()
        node.speed.rate = Float(pow(2, pitchSteps / 12))
        node.player.volume = gain
        node.player.scheduleBuffer(buffer, at: nil, options: [])
        node.player.play()
    }

    func startLoop(_ name: String, gain: Float = 0.35) {
        guard let buffer = buffers[name], engine.isRunning else { return }
        loopNode.stop()
        loopNode.volume = gain
        loopNode.scheduleBuffer(buffer, at: nil, options: [.loops])
        loopNode.play()
    }

    func stopLoop() { loopNode.stop() }

    // MARK: Music

    func startMusic(fadeSeconds: Double) {
        guard let bed = buffers["bed"], engine.isRunning else { return }
        if !musicNode.isPlaying {
            musicNode.scheduleBuffer(bed, at: nil, options: [.loops])
            musicNode.play()
        }
        musicFadeSeconds = fadeSeconds
        musicFadeTarget = 1
    }

    func fadeOutMusic(seconds: Double) {
        musicFadeSeconds = seconds
        musicFadeTarget = 0
    }

    func duckMusic(decibels: Double?) { beatDuckDecibels = decibels }

    func startDrumroll() {
        guard let roll = buffers["drumroll"], engine.isRunning else { return }
        rollNode.stop()
        rollNode.volume = 1
        rollNode.scheduleBuffer(roll, at: nil, options: [.loops])
        rollNode.play()
        // The roll plays even though the bed is faded out.
        musicFadeSeconds = 0.3
        musicFadeTarget = max(musicFadeTarget, 0.001)
        musicBus.outputVolume = levels.music
    }

    func stopDrumroll() { rollNode.stop() }

    /// The closing hit, through the effects bus so it's heard with the music gone.
    func playHit() { play("hit") }

    // MARK: Voice

    /// Plays pregenerated speech (24 kHz mono samples). `onFinished` runs when it has been heard, unless replaced.
    func speak(_ samples: [Float], onFinished: @escaping () -> Void) {
        guard engine.isRunning, !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: mono24, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { onFinished(); return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { if let base = $0.baseAddress { channel.update(from: base, count: samples.count) } }
        voiceGeneration += 1
        let generation = voiceGeneration
        voiceNode.stop()
        voicePlaying = true
        voiceFinished = onFinished
        // Only the generation crosses threads; the callback stays on the main actor.
        voiceNode.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in self?.voiceDone(generation) }
        }
        voiceNode.play()
    }

    private func voiceDone(_ generation: Int) {
        guard generation == voiceGeneration else { return }
        voicePlaying = false
        let finished = voiceFinished
        voiceFinished = nil
        finished?()
    }

    func stopVoice() {
        voiceFinished = nil
        voiceGeneration += 1
        voiceNode.stop()
        voicePlaying = false
    }

    // MARK: Output device

    struct OutputDevice: Identifiable, Hashable {
        let id: AudioDeviceID
        let uid: String
        let name: String
    }

    static func outputDevices() -> [OutputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            func text(_ selector: AudioObjectPropertySelector) -> String? {
                var property = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                var value: Unmanaged<CFString>?
                var valueSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                guard AudioObjectGetPropertyData(id, &property, 0, nil, &valueSize, &value) == noErr, let value else { return nil }
                return value.takeRetainedValue() as String
            }
            guard let uid = text(kAudioDevicePropertyDeviceUID), let name = text(kAudioObjectPropertyName) else { return nil }
            return OutputDevice(id: id, uid: uid, name: name)
        }
    }

    static let outputDeviceDefaultsKey = "demoOutputDeviceUID"

    /// Sends the demo's sound to `uid` (empty: the system default). Remembered for next time.
    @discardableResult
    func useOutputDevice(uid: String) -> Bool {
        UserDefaults.standard.set(uid, forKey: Self.outputDeviceDefaultsKey)
        guard !uid.isEmpty, let device = Self.outputDevices().first(where: { $0.uid == uid }), let unit = engine.outputNode.audioUnit else { return uid.isEmpty }
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }
        var deviceID = device.id
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID,
                                          UInt32(MemoryLayout<AudioDeviceID>.size))
        if wasRunning { try? start() }
        return status == noErr
    }
}
