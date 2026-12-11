//
//  LunoExplainTokens.swift
//  Luno
//
//  Explain Mode (12L) tokens: the explainer's canvas, its lights, the ink of
//  its labels and the handwritten face. Part colours come from the scene
//  spec at runtime, so the hex reader lives here too (LunoDS is the one
//  place colours and fonts are made).
//

import AppKit
import SwiftUI

extension LunoDS {
    enum Explain {
        /// The explainer's background: the LunoDS cream.
        static let canvas = NSColor(red: 0.984, green: 0.965, blue: 0.933, alpha: 1)
        static let keyLight = NSColor(white: 1, alpha: 1)
        static let keyShadow = NSColor(white: 0, alpha: 0.32)
        /// A cool fill from the other side, so shadows aren't flat grey.
        static let fillLight = NSColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)
        /// Warm ambient, so the clay reads as lit by a room.
        static let ambientLight = NSColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        /// The glow a highlighted part gets for a moment.
        static let highlightGlow = NSColor(white: 0.22, alpha: 1)
        /// Leader lines and label text.
        static let labelInk = NSColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        /// A part with no usable colour.
        static let fallbackPartHex: UInt32 = 0xD8CFC0

        /// A spec colour ("#3A7BD5"), or the fallback clay.
        static func color(hex: String) -> NSColor {
            let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            let value = UInt32(digits, radix: 16) ?? fallbackPartHex
            return NSColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }

        /// The handwritten label face: one macOS ships, so nothing third-party is bundled.
        static func handwriting(size: CGFloat) -> NSFont {
            NSFont(name: "Noteworthy-Bold", size: size) ?? NSFont(name: "ChalkboardSE-Bold", size: size) ?? nsHeadingFont(size: size)
        }

        /// Raised 3D lettering (scaled by the scene).
        static let lettering = nsHeadingFont(size: 1)
    }
}
