import CoreGraphics

/// Where a text copy action takes its payload from.
enum LiveTextCopySource: Equatable {
    case selection
    case allText
}

/// What the Escape key should do in a context that can hold a text selection.
enum LiveTextEscapeAction: Equatable {
    case clearSelection
    case closePin
    case leaveTextTool
    case cancelSession
}

/// Which entries of the pinned image menu are available.
struct PinTextMenuState: Equatable {
    var copySelectionEnabled: Bool
    var copyAllEnabled: Bool
    var panelEnabled: Bool
}

/// Pure decisions shared by the pinned image and the screenshot editor.
///
/// The text layer itself lives in the UI layer; everything here is deliberately
/// free of AppKit so it can be unit tested without a running application.
enum LiveTextPolicy {
    /// A left click becomes a text selection only when the text tool is
    /// active, the click is inside the fixed selection and Live Text actually
    /// found text under the pointer. Every other tool keeps its drag
    /// behaviour, so moving the selection and drawing annotations never
    /// change.
    static func shouldStartTextSelection(
        isEditing: Bool,
        textToolActive: Bool,
        point: CGPoint,
        selectionRect: CGRect,
        hasText: Bool
    ) -> Bool {
        guard isEditing, textToolActive, hasText else { return false }
        return selectionRect.contains(point)
    }

    /// Escape clears an active text selection first; only a second Escape
    /// closes the pin.
    static func pinEscapeAction(hasSelection: Bool) -> LiveTextEscapeAction {
        hasSelection ? .clearSelection : .closePin
    }

    /// In the editor Escape clears the selection, then leaves the text tool,
    /// and only then cancels the screenshot session.
    static func editorEscapeAction(
        hasSelection: Bool,
        textToolActive: Bool
    ) -> LiveTextEscapeAction {
        if hasSelection { return .clearSelection }
        return textToolActive ? .leaveTextTool : .cancelSession
    }

    static func pinMenuState(isSupported: Bool, hasSelection: Bool) -> PinTextMenuState {
        PinTextMenuState(
            copySelectionEnabled: isSupported && hasSelection,
            copyAllEnabled: isSupported,
            panelEnabled: isSupported
        )
    }

    /// macOS 13 cannot read the selected substring, so a selection there falls
    /// back to copying the whole recognised text.
    static func copySource(
        hasSelection: Bool,
        selectedTextAvailable: Bool
    ) -> LiveTextCopySource {
        (hasSelection && selectedTextAvailable) ? .selection : .allText
    }
}
