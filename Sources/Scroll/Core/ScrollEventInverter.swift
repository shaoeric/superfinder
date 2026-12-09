import CoreGraphics
import Foundation

/// The four scroll-delta families carried by a `CGEvent`.
///
/// They are kept together because they have to be written back in a specific
/// order: setting the line delta makes macOS recompute the point and fixed
/// point fields, so those must be written last or the event ends up half
/// inverted.
struct ScrollDeltas: Equatable {
    var lineY: Int64 = 0
    var lineX: Int64 = 0
    var pointY: Int64 = 0
    var pointX: Int64 = 0
    var fixedY: Double = 0
    var fixedX: Double = 0

    var inverted: ScrollDeltas {
        ScrollDeltas(
            lineY: -lineY,
            lineX: -lineX,
            pointY: -pointY,
            pointX: -pointX,
            fixedY: -fixedY,
            fixedX: -fixedX
        )
    }
}

/// Reverses every vertical and horizontal scroll delta on a `CGEvent`.
///
/// The event itself is never recreated or re-encoded: only the four delta
/// fields change, so scroll phases, momentum phases and acceleration are
/// preserved. This runs on the event-tap thread and must stay allocation-free
/// apart from the fixed-size value types above.
enum ScrollEventInverter {
    static func deltas(of event: CGEvent) -> ScrollDeltas {
        ScrollDeltas(
            lineY: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            lineX: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            pointY: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            pointX: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
            fixedY: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            fixedX: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        )
    }

    static func apply(_ deltas: ScrollDeltas, to event: CGEvent) {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: deltas.lineY)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: deltas.lineX)
        // Writing the line deltas above makes macOS recompute the pixel and
        // fixed-point values (8x the line delta). Write those afterwards so the
        // event carries exactly the deltas we inverted.
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: deltas.fixedY)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: deltas.fixedX)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: deltas.pointY)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: deltas.pointX)
    }

    static func invert(_ event: CGEvent) {
        apply(deltas(of: event).inverted, to: event)
    }
}
