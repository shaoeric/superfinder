import Foundation

/// Zoom math for a pinned image.
///
/// A pin never resamples its bitmap to zoom. It keeps the original `CGImage`
/// as the layer contents and only changes how many points it is drawn across,
/// so every level is sampled from the same source pixels and a round trip back
/// to actual size is bit-for-bit the same rendering as before.
enum PinZoom {
    static let minimum: CGFloat = 0.1
    static let maximum: CGFloat = 4

    /// Landing inside this band snaps to actual size, so scrolling back ends
    /// on a pixel-exact 100% instead of 103%, which would look slightly soft
    /// and read as "quality changed".
    static let actualSizeBand: CGFloat = 0.02

    /// The window's size in whole points for a zoom level.
    ///
    /// AppKit rounds a window frame whose origin or content rect is
    /// fractional and can grow it by up to a point, which would stretch the
    /// bitmap. The window therefore always gets whole points, rounding up so
    /// the image is never clipped; the image layer keeps the exact scaled size
    /// inside it.
    static func windowSize(for size: CGSize, zoom: CGFloat) -> CGSize {
        let width = size.width * zoom
        let height = size.height * zoom
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        return CGSize(width: max(1, width.rounded(.up)), height: max(1, height.rounded(.up)))
    }

    static func normalized(_ proposed: CGFloat) -> CGFloat {
        guard proposed.isFinite, proposed > 0 else { return 1 }
        let clamped = min(max(proposed, minimum), maximum)
        // The epsilon keeps the band edge (0.98, 1.02) inclusive; without it,
        // binary rounding pushes exactly-0.98 just outside the band.
        if abs(clamped - 1) <= actualSizeBand + 1e-9 { return 1 }
        return clamped
    }

    /// Exponential mapping: one wheel notch is the same relative step at 25%
    /// and at 400%, which additive steps do not manage at either end.
    static func factor(scrollingDeltaY delta: CGFloat, precise: Bool) -> CGFloat {
        guard delta.isFinite else { return 1 }
        let step = precise ? delta * 0.003 : delta * 0.12
        return exp(min(max(step, -0.35), 0.35))
    }

    /// Screen origin that keeps `anchor` (a point in the window's content
    /// coordinates, y up) under the same screen position after a resize.
    static func anchoredOrigin(
        oldOrigin: CGPoint,
        oldSize: CGSize,
        newSize: CGSize,
        anchor: CGPoint
    ) -> CGPoint {
        let fx = oldSize.width > 0 ? anchor.x / oldSize.width : 0
        let fy = oldSize.height > 0 ? anchor.y / oldSize.height : 0
        return CGPoint(
            x: oldOrigin.x + anchor.x - fx * newSize.width,
            y: oldOrigin.y + anchor.y - fy * newSize.height
        )
    }

    /// Keeps at least `minVisible` points of the pin on screen, so zooming at
    /// the screen edge cannot throw the image away.
    static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        visibleFrame: CGRect,
        minVisible: CGFloat = 48
    ) -> CGPoint {
        let lowestX = visibleFrame.minX - size.width + minVisible
        let highestX = visibleFrame.maxX - minVisible
        let lowestY = visibleFrame.minY - size.height + minVisible
        let highestY = visibleFrame.maxY - minVisible
        return CGPoint(
            x: min(max(origin.x, lowestX), highestX),
            y: min(max(origin.y, lowestY), highestY)
        )
    }
}
