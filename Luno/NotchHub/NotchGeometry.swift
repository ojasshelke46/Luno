//
//  NotchGeometry.swift
//  Luno
//
//  Where the notch is and where each state of the Notch Hub sits. Pure maths
//  on screen rectangles (AppKit coordinates, origin bottom left) so it can be
//  tested without a notched Mac.
//

import AppKit

nonisolated struct NotchScreenInfo: Equatable, Sendable {
    let frame: CGRect
    /// `safeAreaInsets.top`: the notch's height, or 0 on screens without one.
    let topInset: CGFloat
    /// `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`: the menu bar on each side of the notch.
    let auxiliaryTopLeft: CGRect?
    let auxiliaryTopRight: CGRect?
    let menuBarHeight: CGFloat

    @MainActor init(_ screen: NSScreen) {
        frame = screen.frame
        topInset = screen.safeAreaInsets.top
        auxiliaryTopLeft = screen.auxiliaryTopLeftArea
        auxiliaryTopRight = screen.auxiliaryTopRightArea
        menuBarHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
    }

    init(frame: CGRect, topInset: CGFloat, auxiliaryTopLeft: CGRect?, auxiliaryTopRight: CGRect?, menuBarHeight: CGFloat) {
        self.frame = frame
        self.topInset = topInset
        self.auxiliaryTopLeft = auxiliaryTopLeft
        self.auxiliaryTopRight = auxiliaryTopRight
        self.menuBarHeight = menuBarHeight
    }

    var hasNotch: Bool { topInset > 0 && auxiliaryTopLeft != nil && auxiliaryTopRight != nil }
}

nonisolated enum NotchGeometry {
    /// Width of the collapsed pill's status wings on each side of the notch.
    static let statusWingWidth: CGFloat = 34
    /// While Luno listens, thinks or speaks the wings widen to hold the word
    /// on the left and its indicator on the right (12L).
    static let voiceWingWidth: CGFloat = 112
    /// The chips under the collapsed pill ("× Clear", follow-ups): gap plus chip height.
    static let chipStripHeight: CGFloat = 40
    /// Without a notch, the collapsed pill is this size at the top centre.
    static let fallbackPillSize = CGSize(width: 190, height: 28)
    static let defaultHubSize = CGSize(width: 760, height: 560)
    static let minimumHubSize = CGSize(width: 600, height: 440)
    static let peekSize = CGSize(width: 460, height: 112)
    static let noticeSize = CGSize(width: 460, height: 108)
    static let drivingSize = CGSize(width: 440, height: 84)
    /// Taller by one caption line per plan line (Prompt 12J), up to four.
    static func drivingSize(planLines: Int) -> CGSize {
        CGSize(width: drivingSize.width, height: drivingSize.height + CGFloat(min(max(planLines, 0), 4)) * 16)
    }
    static let confirmSize = CGSize(width: 480, height: 240)
    static func pickerSize(options: Int) -> CGSize { CGSize(width: 420, height: 108 + CGFloat(min(options, 5)) * 42) }
    /// Room for the hard shadow and the spring's overshoot around the panel.
    static let windowMargin: CGFloat = 16

    /// The physical notch, or a pill-sized area at the top centre when there's none.
    static func notchRect(on screen: NotchScreenInfo) -> CGRect {
        if screen.hasNotch, let left = screen.auxiliaryTopLeft, let right = screen.auxiliaryTopRight {
            let width = right.minX - left.maxX
            return CGRect(x: left.maxX, y: screen.frame.maxY - screen.topInset, width: width, height: screen.topInset)
        }
        let size = CGSize(width: fallbackPillSize.width, height: min(fallbackPillSize.height, screen.menuBarHeight))
        return CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// The display with the notch; otherwise the one with the pointer; otherwise the first.
    static func preferredScreenIndex(_ screens: [NotchScreenInfo], pointer: CGPoint) -> Int? {
        if let notched = screens.firstIndex(where: \.hasNotch) { return notched }
        if let underPointer = screens.firstIndex(where: { $0.frame.contains(pointer) }) { return underPointer }
        return screens.isEmpty ? nil : 0
    }

    /// The hub's size, clamped to fit under the menu bar with a margin.
    static func clampedHubSize(_ size: CGSize, on screen: NotchScreenInfo) -> CGSize {
        let maximum = CGSize(width: screen.frame.width - 2 * windowMargin - 40,
                             height: screen.frame.height - screen.menuBarHeight - 2 * windowMargin - 40)
        return CGSize(width: min(max(size.width, minimumHubSize.width), maximum.width),
                      height: min(max(size.height, minimumHubSize.height), maximum.height))
    }

    /// The window frame for content of `contentSize` hanging from the top of
    /// the screen, centred on the notch.
    static func hangingWindowFrame(contentSize: CGSize, notch: CGRect, screen: NotchScreenInfo) -> CGRect {
        let width = contentSize.width + 2 * windowMargin
        let height = contentSize.height + windowMargin
        var x = notch.midX - width / 2
        x = min(max(x, screen.frame.minX), screen.frame.maxX - width)
        return CGRect(x: x, y: screen.frame.maxY - height, width: width, height: height)
    }

    /// Collapsed: the notch plus a wing on each side, and room for the chip
    /// strip under it when it shows. Only as big as what's drawn, so the
    /// window never covers clickable tabs it doesn't need.
    static func collapsedWindowFrame(notch: CGRect, screen: NotchScreenInfo,
                                     wingWidth: CGFloat = statusWingWidth, chipStripWidth: CGFloat = 0) -> CGRect {
        let pillWidth = notch.width + 2 * wingWidth
        let strip = chipStripWidth > 0 ? chipStripHeight : 0
        return hangingWindowFrame(contentSize: CGSize(width: max(pillWidth, chipStripWidth), height: notch.height + strip),
                                  notch: notch, screen: screen)
    }
}
