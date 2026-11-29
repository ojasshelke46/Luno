//
//  ChatThumbnail.swift
//  Luno
//
//  Small JPEG copies of the (already privacy-shielded) screenshots Luno
//  looked at, kept with the chat.
//

import AppKit
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ChatThumbnail {
    /// Downscales a JPEG so its longest side is at most `maxDimension` pixels.
    static func make(from jpeg: Data, maxDimension: Int = 480) -> Data? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxDimension,
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
