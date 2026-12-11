//
//  ExplainSave.swift
//  Luno
//
//  Explain Mode (12L) slice L6: keeping an explanation. PNG is the frame on
//  screen; GIF and MP4 replay the beats off screen (a slow turn per beat,
//  the narration burned in as captions; the MP4 also carries the narration
//  and the effects as sound, see ExplainSoundtrack); Notes gets a note with the picture,
//  the narration and the sources. Nothing is written until the user picks
//  where, and Notes is only touched when they choose it.
//

import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum ExplainSaveFormat: String, CaseIterable, Sendable {
    case png, gif, mp4, notes

    var menuTitle: String {
        switch self {
        case .png: "Save picture (PNG)…"
        case .gif: "Save animation (GIF)…"
        case .mp4: "Save video (MP4)…"
        case .notes: "Add to Notes"
        }
    }

    var contentType: UTType? {
        switch self {
        case .png: .png
        case .gif: .gif
        case .mp4: .mpeg4Movie
        case .notes: nil
        }
    }
}

/// One exported frame and how long it stays up.
nonisolated struct ExplainFrame: @unchecked Sendable {
    var image: CGImage
    var duration: Double
    /// The beat it shows, so a soundtrack can hold it for that beat's narration.
    var beat: Int = 0
}

@MainActor
enum ExplainSave {
    /// Exported width in pixels (height follows the window's shape).
    static let exportWidth: CGFloat = 960
    /// Frames per beat in the GIF and MP4: the model turns a little through each.
    static let framesPerBeat = 6
    static let degreesPerFrame = 2.5

    // MARK: Frames

    /// The beats replayed on a fresh scene, each held for its reading time.
    static func frames(of spec: SceneSpec, size: CGSize) -> [ExplainFrame] {
        let scene = ExplainScene(spec: spec, streaming: false)
        scene.stopOrbit()
        var frames: [ExplainFrame] = []
        for (beatIndex, beat) in spec.beats.enumerated() {
            scene.perform(beat, animated: false)
            let hold = BeatPlayer.silentDuration(of: beat, pace: 1)
            for step in 0..<framesPerBeat {
                if step > 0 { scene.nudge(yaw: degreesPerFrame, pitch: 0) }
                guard let (image, _) = ExplainRender.image(of: scene, size: size, scale: 1),
                      let captioned = captioned(image, caption: beat.say, title: spec.title) else { continue }
                frames.append(ExplainFrame(image: captioned, duration: hold / Double(framesPerBeat), beat: beatIndex))
            }
            // The next beat may reveal parts: let it reframe.
            scene.isUserSteering = false
        }
        return frames
    }

    /// One still per beat (2D visuals and text): the picture with that beat's caption.
    static func frames(beats: [SceneSpec.Beat], title: String, render: (Int) -> NSImage?) -> [ExplainFrame] {
        beats.enumerated().compactMap { index, beat in
            guard let image = render(index), let captioned = captioned(image, caption: beat.say, title: title) else { return nil }
            return ExplainFrame(image: captioned, duration: BeatPlayer.silentDuration(of: beat, pace: 1), beat: index)
        }
    }

    /// A 2D visual as a picture on the explainer's canvas.
    static func boardImage(_ board: Explain2DBoard, size: CGSize, scale: CGFloat = 2) -> NSImage? {
        let content = Explain2DView(board: board, isStill: true)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: LunoDS.Explain.canvas))
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.nsImage
    }

    /// A 2D visual at the end of each beat.
    static func frames(of board: Explain2DBoard, size: CGSize) -> [ExplainFrame] {
        frames(beats: board.spec.beats, title: board.spec.title) { index in
            boardImage(board.replayed(through: index), size: size, scale: exportWidth / size.width)
        }
    }

    /// The picture with the lowercase title at the top and the caption in a dark band at the bottom.
    static func captioned(_ image: NSImage, caption: String, title: String) -> CGImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Even sizes: H.264 needs them.
        let width = source.width / 2 * 2, height = source.height / 2 * 2
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let unit = CGFloat(width) / exportWidth
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let titleText = NSAttributedString(string: SceneSpec.displayTitle(title), attributes: [
            .font: LunoDS.nsHeadingFont(size: 22 * unit), .foregroundColor: NSColor(LunoDS.Colors.ink),
        ])
        titleText.draw(at: CGPoint(x: 20 * unit, y: CGFloat(height) - 40 * unit))
        if !caption.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let text = NSAttributedString(string: caption, attributes: [
                .font: LunoDS.nsBodyFont(size: 17 * unit, weight: .medium), .foregroundColor: NSColor(LunoDS.Colors.white), .paragraphStyle: paragraph,
            ])
            let maxWidth = CGFloat(width) - 120 * unit
            let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
            let band = CGRect(x: (CGFloat(width) - bounds.width) / 2 - 16 * unit, y: 18 * unit,
                              width: bounds.width + 32 * unit, height: bounds.height + 16 * unit)
            NSColor(LunoDS.Colors.ink).withAlphaComponent(0.82).setFill()
            NSBezierPath(roundedRect: band, xRadius: LunoDS.Radius.small * unit, yRadius: LunoDS.Radius.small * unit).fill()
            text.draw(with: band.insetBy(dx: 16 * unit, dy: 8 * unit), options: [.usesLineFragmentOrigin])
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    // MARK: Encoding

    static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func jpegData(_ image: CGImage, quality: Double = 0.8) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    /// A looping GIF.
    static func gif(_ frames: [ExplainFrame]) -> Data? {
        guard !frames.isEmpty else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil) else { return nil }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            let delay = max(frame.duration, 0.02)
            CGImageDestinationAddImage(destination, frame.image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
            ]] as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// An H.264 video, each frame held for its duration, with `audio` (mono, `ExplainSoundtrack.sampleRate`)
    /// as an AAC track when given. Video and sound are appended in time order: a writer fed one
    /// track ahead of the other stops accepting either.
    nonisolated static func mp4(_ frames: [ExplainFrame], audio: [Float]? = nil, to url: URL) async throws {
        guard let first = frames.first else { throw CocoaError(.fileWriteUnknown) }
        let width = first.image.width, height = first.image.height
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        let samples = audio ?? []
        let audioFormat = samples.isEmpty ? nil : audioFormatDescription()
        var audioInput: AVAssetWriterInput?
        if audioFormat != nil {
            let candidate = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: ExplainSoundtrack.sampleRate,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000,
            ])
            candidate.expectsMediaDataInRealTime = false
            if writer.canAdd(candidate) {
                writer.add(candidate)
                audioInput = candidate
            }
        }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var time = CMTime.zero
        var frameIndex = 0
        var audioOffset = audioInput == nil ? samples.count : 0
        let chunk = Int(ExplainSoundtrack.sampleRate / 2)
        let deadline = ContinuousClock.now + .seconds(120)
        while frameIndex < frames.count || audioOffset < samples.count {
            guard ContinuousClock.now < deadline else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            let audioSeconds = Double(audioOffset) / ExplainSoundtrack.sampleRate
            let videoTurn = frameIndex < frames.count && (audioOffset >= samples.count || time.seconds <= audioSeconds)
            if videoTurn, input.isReadyForMoreMediaData {
                let frame = frames[frameIndex]
                guard let buffer = pixelBuffer(frame.image, pool: adaptor.pixelBufferPool, width: width, height: height),
                      adaptor.append(buffer, withPresentationTime: time) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                time = CMTimeAdd(time, CMTime(seconds: frame.duration, preferredTimescale: 600))
                frameIndex += 1
                if frameIndex == frames.count { input.markAsFinished() }
            } else if !videoTurn, let audioInput, let audioFormat, audioInput.isReadyForMoreMediaData {
                let end = min(samples.count, audioOffset + chunk)
                guard let buffer = audioSampleBuffer(samples[audioOffset..<end], startingAt: audioOffset, format: audioFormat),
                      audioInput.append(buffer) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                audioOffset = end
                if audioOffset == samples.count { audioInput.markAsFinished() }
            } else {
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        if frames.isEmpty { input.markAsFinished() }
        // Ends exactly when the last frame's time is up, so that frame is held for its full duration.
        writer.endSession(atSourceTime: time)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// 32-bit float mono at the soundtrack's rate, as the AAC encoder's input.
    nonisolated private static func audioFormatDescription() -> CMAudioFormatDescription? {
        var description = AudioStreamBasicDescription(
            mSampleRate: ExplainSoundtrack.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1,
            mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        return format
    }

    nonisolated private static func audioSampleBuffer(_ samples: ArraySlice<Float>, startingAt offset: Int, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let byteCount = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = samples.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var buffer: CMSampleBuffer?
        let start = CMTime(value: CMTimeValue(offset), timescale: CMTimeScale(ExplainSoundtrack.sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                                                   sampleCount: samples.count, presentationTimeStamp: start,
                                                                   packetDescriptions: nil, sampleBufferOut: &buffer) == noErr else { return nil }
        return buffer
    }

    nonisolated private static func pixelBuffer(_ image: CGImage, pool: CVPixelBufferPool?, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        if buffer == nil {
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32ARGB, nil, &buffer)
        }
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    // MARK: Notes

    nonisolated static func escapedHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// The note's body: title, picture, the narration as paragraphs, sources.
    nonisolated static func notesHTML(title: String, picture: Data?, beats: [String], sources: [SceneSpec.Source]) -> String {
        var html = "<h1>\(escapedHTML(SceneSpec.displayTitle(title)))</h1>"
        if let picture { html += "<div><img src=\"data:image/jpeg;base64,\(picture.base64EncodedString())\"></div>" }
        html += beats.map { "<p>\(escapedHTML($0))</p>" }.joined()
        let linked = sources.map { source in
            source.url.map { "<li><a href=\"\(escapedHTML($0))\">\(escapedHTML(source.title))</a></li>" } ?? "<li>\(escapedHTML(source.title))</li>"
        }
        if !linked.isEmpty { html += "<p>Sources</p><ul>\(linked.joined())</ul>" }
        return html
    }

    /// AppleScript that makes the note (strings escaped for an AppleScript literal).
    nonisolated static func notesScript(title: String, html: String) -> String {
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return "tell application \"Notes\" to make new note with properties {name:\(literal(SceneSpec.displayTitle(title))), body:\(literal(html))}"
    }

    /// Asks where to save (Downloads first), or nil if cancelled.
    static func chooseDestination(_ format: ExplainSaveFormat, title: String) -> URL? {
        guard let type = format.contentType else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = DiagramCardController.fileName(for: SceneSpec.displayTitle(title)) + "." + (type.preferredFilenameExtension ?? format.rawValue)
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }
}
