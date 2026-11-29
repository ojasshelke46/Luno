//
//  LunoSurface.swift
//  Luno
//
//  The building blocks every LunoDS component is made of: the outlined
//  surface with its hard shadow, the press feel shared by everything
//  clickable, hover lift, popup entrances, list stagger and the pointer cursor.
//

import AppKit
import SwiftUI

// MARK: - Outlined surface with a hard shadow

/// A flat fill, an ink outline and a solid offset shadow with no blur.
/// `shadow` is the offset of the shadow block; `.zero` hides it.
struct LunoSurfaceModifier: ViewModifier {
    @Environment(\.lunoPalette) private var palette
    var fill: Color?
    var radius: CGFloat
    var border: CGFloat
    var shadow: CGSize
    var outline: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(palette.shadow).offset(shadow)
                    shape.fill(fill ?? palette.surface)
                }
            }
            .overlay { shape.strokeBorder(outline ?? palette.line, lineWidth: border) }
    }
}

extension View {
    /// The neo brutal surface: `fill` defaults to the palette's surface.
    func lunoSurface(fill: Color? = nil,
                     radius: CGFloat = LunoDS.Radius.card,
                     border: CGFloat = LunoDS.Border.large,
                     shadow: CGSize = LunoDS.Shadow.small,
                     outline: Color? = nil) -> some View {
        modifier(LunoSurfaceModifier(fill: fill, radius: radius, border: border, shadow: shadow, outline: outline))
    }
}

// MARK: - The press feel (every clickable thing)

/// Pressing slides the surface down and right by its shadow offset while the
/// shadow shrinks to nothing, so it lands where its shadow was; releasing
/// springs it back. Hovering lifts it: up and left 1 pt, shadow 2 pt bigger.
struct LunoPressable<Label: View>: View {
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    let isPressed: Bool
    let fill: Color?
    let radius: CGFloat
    let border: CGFloat
    let restingShadow: CGSize
    @ViewBuilder let label: Label
    @State private var isHovering = false

    var body: some View {
        let lifted = isHovering && isEnabled && !isPressed
        let travel = isPressed && isEnabled ? restingShadow : (lifted ? CGSize(width: -1, height: -1) : .zero)
        let shadow: CGSize = {
            if !isEnabled { return .zero }
            if isPressed { return .zero }
            let growth = lifted ? LunoDS.Shadow.hoverGrowth : 0
            return CGSize(width: restingShadow.width + growth, height: restingShadow.height + growth)
        }()
        label
            .lunoSurface(fill: isEnabled ? fill : palette.mutedFill, radius: radius, border: border, shadow: shadow,
                         outline: isEnabled ? nil : palette.secondaryText)
            .opacity(isEnabled ? 1 : 0.75)
            .offset(reduceMotion ? .zero : travel)
            .animation(isPressed ? LunoDS.Motion.pressDown : LunoDS.Motion.pressRelease, value: isPressed)
            .animation(LunoDS.Motion.hover, value: lifted)
            .onHover { isHovering = $0 }
            .lunoPointerCursor(isEnabled: isEnabled)
    }
}

// MARK: - Pointer cursor

extension View {
    /// Every clickable thing shows the pointing hand on hover.
    func lunoPointerCursor(isEnabled: Bool = true) -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active where isEnabled: NSCursor.pointingHand.set()
            case .ended: NSCursor.arrow.set()
            default: break
            }
        }
    }
}

// MARK: - Popups: open with a springy overshoot, close fast

/// Use as a transition for anything that pops up (menus, toasts, panels).
/// Opening: from 0.92 scale, 2° rotation and no shadow to rest. Closing: a
/// quick shrink to 0.95 with a fade. Reduce Motion: fades only.
struct LunoPopEffect: ViewModifier {
    let progress: Double  // 0 = hidden, 1 = shown
    let anchor: UnitPoint
    /// False with Reduce Motion: opacity only, no scale or rotation.
    var travels = true

    func body(content: Content) -> some View {
        let scale = travels ? LunoDS.Motion.popInStartScale + (1 - LunoDS.Motion.popInStartScale) * progress : 1
        let rotation = travels ? LunoDS.Motion.popInStartRotation * (1 - progress) : 0
        content
            .scaleEffect(scale, anchor: anchor)
            .rotationEffect(.degrees(rotation), anchor: anchor)
            .opacity(progress)
    }
}

extension AnyTransition {
    static func lunoPop(anchor: UnitPoint = .center, reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion { return .opacity.animation(LunoDS.Motion.reducedMotionFade) }
        let insertion = AnyTransition.modifier(active: LunoPopEffect(progress: 0, anchor: anchor),
                                               identity: LunoPopEffect(progress: 1, anchor: anchor))
            .animation(LunoDS.Motion.popIn)
        let removal = AnyTransition.scale(scale: LunoDS.Motion.popOutScale, anchor: anchor)
            .combined(with: .opacity)
            .animation(LunoDS.Motion.popOut)
        return .asymmetric(insertion: insertion, removal: removal)
    }
}

/// For views that appear with their window (panels, the gallery's demos):
/// pops in once on appear.
struct LunoPopInOnAppear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchor: UnitPoint
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .modifier(LunoPopEffect(progress: shown ? 1 : 0, anchor: anchor, travels: !reduceMotion))
            .onAppear {
                withAnimation((reduceMotion ? LunoDS.Motion.reducedMotionFade : LunoDS.Motion.popIn).delay(delay)) { shown = true }
            }
    }
}

// MARK: - List stagger

/// Rows rise 8 pt and fade in, 40 ms apart. Content is never left hidden:
/// with Reduce Motion it only fades.
struct LunoStaggerIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                let delay = Double(min(index, 12)) * LunoDS.Motion.staggerStep
                withAnimation((reduceMotion ? LunoDS.Motion.reducedMotionFade : LunoDS.Motion.popIn).delay(delay)) { shown = true }
            }
    }
}

extension View {
    func lunoPopInOnAppear(anchor: UnitPoint = .center, delay: Double = 0) -> some View {
        modifier(LunoPopInOnAppear(anchor: anchor, delay: delay))
    }
    func lunoStaggerIn(index: Int) -> some View { modifier(LunoStaggerIn(index: index)) }
}

// MARK: - Speech bubble

/// A rounded bubble with a small tail on its top-left corner, pointing up and
/// left at the mascot by the cursor.
struct LunoBubbleShape: InsettableShape {
    var radius: CGFloat = 14
    var tailSize: CGFloat = 10
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let body = CGRect(x: rect.minX + tailSize * 0.6, y: rect.minY + tailSize * 0.6,
                          width: rect.width - tailSize * 0.6, height: rect.height - tailSize * 0.6)
        var path = Path(roundedRect: body, cornerRadius: radius, style: .continuous)
        var tail = Path()
        tail.move(to: CGPoint(x: body.minX + radius * 0.4, y: body.minY + radius * 1.6))
        tail.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        tail.addLine(to: CGPoint(x: body.minX + radius * 1.6, y: body.minY + radius * 0.4))
        tail.closeSubpath()
        path = path.union(tail)
        return path
    }

    func inset(by amount: CGFloat) -> LunoBubbleShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

extension View {
    /// White bubble, ink outline, hard shadow, tail at top left.
    func lunoBubble(fill: Color? = nil) -> some View {
        modifier(LunoBubbleModifier(fill: fill))
    }
}

private struct LunoBubbleModifier: ViewModifier {
    @Environment(\.lunoPalette) private var palette
    let fill: Color?

    func body(content: Content) -> some View {
        content
            .padding(.leading, 6)
            .padding(.top, 6)
            .background {
                ZStack {
                    LunoBubbleShape().fill(palette.shadow).offset(LunoDS.Shadow.small)
                    LunoBubbleShape().fill(fill ?? palette.surface)
                    LunoBubbleShape().strokeBorder(palette.line, lineWidth: LunoDS.Border.small)
                }
            }
    }
}
