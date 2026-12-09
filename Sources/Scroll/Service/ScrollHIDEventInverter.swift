import CoreFoundation
import CoreGraphics

// The IOHID event inside a CGEvent is not exposed by the public SDK headers
// shipped with the command line tools, but the symbols are exported by IOKit
// and CoreGraphics. Declaring just the three functions we use keeps the app
// free of a private framework and lets the linker resolve them normally.
@_silgen_name("CGEventCopyIOHIDEvent")
private func sfCopyIOHIDEvent(_ event: CGEvent) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOHIDEventGetFloatValue")
private func sfIOHIDEventGetFloatValue(_ event: CFTypeRef, _ field: UInt32) -> Double

@_silgen_name("IOHIDEventSetFloatValue")
private func sfIOHIDEventSetFloatValue(_ event: CFTypeRef, _ field: UInt32, _ value: Double)

/// WebKit derives its wheel deltas from the IOHID event embedded in the
/// CGEvent, not only from the CGEvent fields. Inverting the fields alone leaves
/// Safari (and every other WebKit view) scrolling in the system direction, so
/// mirror the inversion into the embedded event as well.
enum ScrollHIDEventInverter {
    // IOHIDEventFieldBase(kIOHIDEventTypeScroll) == 6 << 16; X and Y follow it.
    private static let scrollXField: UInt32 = 0x0006_0000
    private static let scrollYField: UInt32 = 0x0006_0001

    static func invert(_ event: CGEvent) {
        guard let copied = sfCopyIOHIDEvent(event) else { return }
        let hidEvent = copied.takeRetainedValue()
        let x = sfIOHIDEventGetFloatValue(hidEvent, scrollXField)
        let y = sfIOHIDEventGetFloatValue(hidEvent, scrollYField)
        sfIOHIDEventSetFloatValue(hidEvent, scrollXField, -x)
        sfIOHIDEventSetFloatValue(hidEvent, scrollYField, -y)
    }
}
