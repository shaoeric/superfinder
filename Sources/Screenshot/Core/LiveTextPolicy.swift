import Foundation

/// What the Escape key should do in a pinned image that can hold a text
/// selection.
enum LiveTextEscapeAction: Equatable {
    case clearSelection
    case closePin
}

/// Which entries of the pinned image menu are available.
struct PinTextMenuState: Equatable {
    var copySelectionEnabled: Bool
    var copyAllEnabled: Bool
    var panelEnabled: Bool
}

/// Pure decisions shared by the pinned image and its context menu.
///
/// Everything here is free of AppKit so it can be unit tested without a running
/// application; the geometry itself lives in `TextSelectionModel`.
enum LiveTextPolicy {
    /// Escape clears an active text selection first; only a second Escape
    /// closes the pin.
    static func pinEscapeAction(hasSelection: Bool) -> LiveTextEscapeAction {
        hasSelection ? .clearSelection : .closePin
    }

    /// Copying the whole transcript and opening the proofreading panel are
    /// always possible once the pin exists; copying a selection needs one.
    static func pinMenuState(hasSelection: Bool) -> PinTextMenuState {
        PinTextMenuState(
            copySelectionEnabled: hasSelection,
            copyAllEnabled: true,
            panelEnabled: true
        )
    }
}
