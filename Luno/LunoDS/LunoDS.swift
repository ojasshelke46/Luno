//
//  LunoDS.swift
//  Luno
//
//  Luno's design tokens: the neo brutal world from docs/design/references.
//  Thick ink outlines, hard offset shadows with no blur, flat bright fills on
//  cream, Space Grotesk for headings and Inter for everything else.
//
//  Every view takes its colours, type, spacing, radii, borders, shadows and
//  motion from here. scripts/check-design-tokens.sh fails on hardcoded colours
//  or fonts anywhere else in Luno/.
//

import AppKit
import CoreText
import SwiftUI

enum LunoDS {
    // MARK: - Colour

    /// The fixed colours. Views use `LunoPalette` roles for grounds, text and
    /// lines (they change in dark mode) and these accents for fills (they don't).
    enum Colors {
        static let cream = Color(hex: 0xFBF6EE)
        static let ink = Color(hex: 0x121212)
        static let white = Color(hex: 0xFFFFFF)
        static let lunoYellow = Color(hex: 0xFFD22E)
        static let researchGreen = Color(hex: 0x5BF29B)
        static let browserPurple = Color(hex: 0x9B5CF6)
        static let writerPink = Color(hex: 0xFF4FA3)
        static let coderCyan = Color(hex: 0x19DAF5)
        static let workflowOrange = Color(hex: 0xFF7A1A)
        static let lime = Color(hex: 0xD4F53C)
        static let errorRed = Color(hex: 0xFF5A5F)
        static let mutedGray = Color(hex: 0x9A968F)

        /// The notch's own black, so the collapsed hub disappears into it.
        static let notchBlack = Color(hex: 0x000000)

        static let darkBackground = Color(hex: 0x151515)
        static let darkSurface = Color(hex: 0x232323)

        /// Text on every accent fill is ink, in both themes (all fills pass
        /// 4.5:1 with ink except purple, where labels are semibold or larger).
        static let onAccent = ink
    }

    // MARK: - Type

    enum FontFace {
        /// PostScript names of the bundled variable fonts' named instances.
        static let headingBold = "SpaceGrotesk-Light_Bold"
        static let bodyRegular = "Inter-Regular"
        static let bodyMedium = "Inter-Regular_Medium"
        static let bodySemibold = "Inter-Regular_SemiBold"
        static let bodyBold = "Inter-Regular_Bold"

        private static let fontFiles = ["SpaceGrotesk-Variable", "Inter-Variable"]
        nonisolated(unsafe) private static var registered = false

        /// Registers Space Grotesk and Inter for this process. Called once at
        /// launch; harnesses pass the repo's Luno/Fonts folder.
        static func registerBundledFonts(in directory: URL? = nil) {
            guard !registered else { return }
            registered = true
            for name in fontFiles {
                let url = directory?.appendingPathComponent("\(name).ttf")
                    ?? Bundle.main.url(forResource: name, withExtension: "ttf")
                    ?? Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                guard let url else { continue }
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    /// The type scale. Two faces, five sizes doing the visible work.
    enum TextStyle: CaseIterable {
        /// Big panel headings ("Ask anything. See it done.")
        case display
        /// Window and section titles
        case title
        /// Card titles
        case headline
        /// Running text
        case body
        /// Controls and secondary lines
        case callout
        /// Chips, timestamps, counts
        case caption

        var size: CGFloat {
            switch self {
            case .display: 34
            case .title: 22
            case .headline: 16
            case .body: 14
            case .callout: 13
            case .caption: 11.5
            }
        }

        var fontName: String {
            switch self {
            case .display, .title, .headline: FontFace.headingBold
            case .body: FontFace.bodyRegular
            case .callout: FontFace.bodyMedium
            case .caption: FontFace.bodySemibold
            }
        }

        /// Headings run tight (-0.02 to -0.03em); text keeps the face's spacing.
        var tracking: CGFloat {
            switch self {
            case .display: -1.0
            case .title: -0.5
            case .headline: -0.2
            case .body, .callout, .caption: 0
            }
        }

        var lineSpacing: CGFloat {
            switch self {
            case .display: -2
            case .title, .headline: 0
            case .body: 4
            case .callout, .caption: 2
            }
        }

        var font: Font { .custom(fontName, fixedSize: size) }
    }

    static func font(_ style: TextStyle) -> Font { style.font }

    /// Inter at a given weight, for numbers and the odd control that needs it.
    static func bodyFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = FontFace.bodyBold
        case .semibold: name = FontFace.bodySemibold
        case .medium: name = FontFace.bodyMedium
        default: name = FontFace.bodyRegular
        }
        return .custom(name, fixedSize: size)
    }

    static func headingFont(size: CGFloat) -> Font { .custom(FontFace.headingBold, fixedSize: size) }

    /// The same faces as NSFont, for drawing into PDFs and images.
    static func nsHeadingFont(size: CGFloat) -> NSFont {
        NSFont(name: FontFace.headingBold, size: size) ?? .boldSystemFont(ofSize: size)
    }

    static func nsBodyFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = FontFace.bodyBold
        case .semibold: name = FontFace.bodySemibold
        case .medium: name = FontFace.bodyMedium
        default: name = FontFace.bodyRegular
        }
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    /// CGColors for drawing code.
    static func cgColor(_ color: Color) -> CGColor { NSColor(color).cgColor }

    /// Code only (blocks in answers, technical tables): the system monospaced face.
    static func codeFont(size: CGFloat = 12.5) -> Font { .system(size: size, design: .monospaced) }

    // MARK: - Space, shape, depth

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 8
        static let button: CGFloat = 12
        static let card: CGFloat = 18
        static let panel: CGFloat = 24
    }

    enum Border {
        /// Buttons, chips, inputs, tiles.
        static let small: CGFloat = 2.5
        /// Cards and panels.
        static let large: CGFloat = 3
    }

    enum Shadow {
        /// Solid ink, no blur, down and to the right.
        static let small = CGSize(width: 4, height: 5)
        static let large = CGSize(width: 6, height: 7)
        /// Hovered things lift: the shadow grows by this much.
        static let hoverGrowth: CGFloat = 2
    }

    // MARK: - Motion

    /// One motion language. Presses land fast and spring back; popups overshoot
    /// a little; exits are quicker than entrances. With Reduce Motion, views
    /// use `reducedMotionFade` and drop travel, scale and rotation.
    enum Motion {
        /// Pressing down: lands in under 100 ms so the click feels heard.
        static let pressDown = Animation.easeOut(duration: 0.08)
        /// Releasing: springs back with a small bounce.
        static let pressRelease = Animation.spring(response: 0.3, dampingFraction: 0.55)
        /// Hover lift.
        static let hover = Animation.easeOut(duration: 0.15)
        /// Popups open from 0.92 with an overshoot; settles in about 280 ms.
        static let popIn = Animation.spring(response: 0.3, dampingFraction: 0.62)
        static let popInStartScale: CGFloat = 0.92
        static let popInStartRotation: Double = 2
        /// Popups close fast.
        static let popOut = Animation.easeOut(duration: 0.16)
        static let popOutScale: CGFloat = 0.95
        /// Toggles, tabs and other state changes.
        static let stateChange = Animation.spring(response: 0.28, dampingFraction: 0.7)
        /// Lists stagger their rows by this much.
        static let staggerStep: Double = 0.04
        /// Progress and counting numbers.
        static let valueChange = Animation.spring(response: 0.6, dampingFraction: 0.85)
        static let reducedMotionFade = Animation.easeOut(duration: 0.18)
    }
}

// MARK: - Palette roles (light and dark)

/// Grounds, text and lines. Light cream is Luno's look; dark exists for the
/// gallery and for a later theme setting.
struct LunoPalette: Equatable, Sendable {
    let isDark: Bool
    /// Window and panel ground.
    let background: Color
    /// Cards, inputs, buttons that aren't filled.
    let surface: Color
    /// Running text and icons.
    let text: Color
    /// Second lines, timestamps. Still passes 4.5:1 on both grounds.
    let secondaryText: Color
    /// Outlines.
    let line: Color
    /// The hard shadow.
    let shadow: Color
    /// Disabled fills and empty tracks.
    let mutedFill: Color

    static let light = LunoPalette(
        isDark: false,
        background: LunoDS.Colors.cream,
        surface: LunoDS.Colors.white,
        text: LunoDS.Colors.ink,
        secondaryText: Color(hex: 0x57524A),
        line: LunoDS.Colors.ink,
        shadow: LunoDS.Colors.ink,
        mutedFill: Color(hex: 0xEDE7DC)
    )

    static let dark = LunoPalette(
        isDark: true,
        background: LunoDS.Colors.darkBackground,
        surface: LunoDS.Colors.darkSurface,
        text: LunoDS.Colors.cream,
        secondaryText: Color(hex: 0xC9C2B6),
        line: LunoDS.Colors.cream,
        shadow: LunoDS.Colors.cream,
        mutedFill: Color(hex: 0x34322E)
    )
}

extension EnvironmentValues {
    /// Luno is always light cream for now (the user's choice); the gallery
    /// sets `.dark` to review the dark variant.
    @Entry var lunoPalette: LunoPalette = .light
}

extension View {
    func lunoPalette(_ palette: LunoPalette) -> some View {
        environment(\.lunoPalette, palette)
            .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }
}

// MARK: - Text styles

extension View {
    /// Applies a LunoDS text style: face, size, tracking and leading.
    func lunoText(_ style: LunoDS.TextStyle) -> some View {
        font(style.font).tracking(style.tracking).lineSpacing(style.lineSpacing)
    }
}

// MARK: - Hex colours (LunoDS only)

extension Color {
    /// sRGB from 0xRRGGBB. Only LunoDS defines colours; the design lint
    /// refuses this initializer anywhere else.
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - Contrast (used by tests and the gallery)

enum LunoContrast {
    /// WCAG relative luminance of an sRGB colour.
    static func luminance(_ color: Color) -> Double {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        func channel(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
    }

    static func ratio(_ first: Color, _ second: Color) -> Double {
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }
}
