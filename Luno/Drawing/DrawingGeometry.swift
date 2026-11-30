//
//  DrawingGeometry.swift
//  Luno
//
//  Every coordinate change a drawing goes through, in one tested place:
//  the brain's downscaled screenshot pixels → display points → global
//  points; and for the precision pass, a full-resolution crop's pixels back
//  to screenshot pixels. Retina scale, several displays and negative
//  display origins are all just these rectangles.
//

import CoreGraphics

nonisolated enum DrawingGeometry {
    /// A screenshot pixel to display-local points (top-left origin).
    static func displayPoint(ofPixel pixel: CGPoint, pixelSize: CGSize, displaySize: CGSize) -> CGPoint {
        CGPoint(x: pixel.x * displaySize.width / max(pixelSize.width, 1), y: pixel.y * displaySize.height / max(pixelSize.height, 1))
    }

    static func pixel(ofDisplayPoint point: CGPoint, pixelSize: CGSize, displaySize: CGSize) -> CGPoint {
        CGPoint(x: point.x * pixelSize.width / max(displaySize.width, 1), y: point.y * pixelSize.height / max(displaySize.height, 1))
    }

    /// A display (AppKit frame, bottom-left origin) as global top-left (CG) coordinates.
    static func displayRectCG(_ appKitFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: appKitFrame.minX, y: primaryHeight - appKitFrame.maxY, width: appKitFrame.width, height: appKitFrame.height)
    }

    /// Display-local points to global CG points.
    static func globalPoint(_ local: CGPoint, displayFrame: CGRect, primaryHeight: CGFloat) -> CGPoint {
        let display = displayRectCG(displayFrame, primaryHeight: primaryHeight)
        return CGPoint(x: display.minX + local.x, y: display.minY + local.y)
    }

    /// The precision pass's crop: a square of `side` points around a display-local point, kept on the display.
    static func cropRect(around local: CGPoint, side: CGFloat, displaySize: CGSize) -> CGRect {
        let width = min(side, displaySize.width), height = min(side, displaySize.height)
        let x = min(max(local.x - width / 2, 0), displaySize.width - width)
        let y = min(max(local.y - height / 2, 0), displaySize.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// A pixel in the full-resolution crop back to display-local points.
    static func displayPoint(ofCropPixel pixel: CGPoint, cropRect: CGRect, cropPixelSize: CGSize) -> CGPoint {
        CGPoint(x: cropRect.minX + pixel.x * cropRect.width / max(cropPixelSize.width, 1),
                y: cropRect.minY + pixel.y * cropRect.height / max(cropPixelSize.height, 1))
    }

    /// How far a mark is from where it should be, in points.
    static func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }
}
