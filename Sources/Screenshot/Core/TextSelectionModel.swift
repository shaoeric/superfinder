import CoreGraphics
import Foundation

/// One recognised text line, expressed in view points with the origin at the
/// bottom left — the same space the pinned bitmap is drawn in.
struct RecognizedTextLine {
    let text: String
    let rect: CGRect
    /// Character box for one Character index, in the same space.
    let characterRect: (Int) -> CGRect?
}

struct TextSelectionRange: Equatable {
    var startLine: Int
    var startCharacter: Int
    var endLine: Int
    var endCharacter: Int
}

/// Geometry and text of a recognised pinned image.
///
/// Everything the cursor, hit testing and the selection highlight use comes
/// from this one model, so they can never disagree with each other.
final class TextSelectionModel {
    let lines: [RecognizedTextLine]

    /// Hovering slightly above or below a line still counts as text.
    static let hitInset = CGSize(width: 2, height: 4)

    init(lines: [RecognizedTextLine]) {
        self.lines = lines
    }

    var transcript: String {
        lines.map(\.text).joined(separator: "\n")
    }

    var isEmpty: Bool { lines.isEmpty }

    func lineIndex(at point: CGPoint) -> Int? {
        for (index, line) in lines.enumerated() {
            let box = line.rect.insetBy(dx: -Self.hitInset.width, dy: -Self.hitInset.height)
            if box.contains(point) { return index }
        }
        return nil
    }

    /// Line index clamping a point that left the text block, so a drag that
    /// overshoots the last line still extends the selection instead of dying.
    func clampedLineIndex(at point: CGPoint) -> Int {
        guard let first = lines.first, let last = lines.last else { return 0 }
        if point.y > first.rect.insetBy(dx: 0, dy: -Self.hitInset.height).maxY { return 0 }
        if point.y < last.rect.insetBy(dx: 0, dy: -Self.hitInset.height).minY { return lines.count - 1 }
        var best = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, line) in lines.enumerated() {
            let distance = abs(point.y - line.rect.midY)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    /// Character box restricted to its own line.
    ///
    /// Vision occasionally returns a box that does not belong to the line — a
    /// full-width or full-image rectangle for a stray glyph. Unioning those
    /// produced a highlight that started at the top-left corner and covered
    /// blank space, so anything outside the line falls back to an even slice of
    /// the line instead.
    func characterRect(inLine lineIndex: Int, at character: Int) -> CGRect {
        guard lines.indices.contains(lineIndex) else { return .zero }
        let line = lines[lineIndex]
        let count = CGFloat(max(1, line.text.count))
        let clampedIndex = CGFloat(max(0, min(character, line.text.count)))
        let fallback = CGRect(
            x: line.rect.minX + line.rect.width * clampedIndex / count,
            y: line.rect.minY,
            width: max(1, line.rect.width / count),
            height: line.rect.height
        )
        guard let raw = line.characterRect(character), raw.width > 0.5, raw.height > 0.5 else {
            return fallback
        }
        let tolerance = max(2, line.rect.height * 0.5)
        let allowed = line.rect.insetBy(dx: -tolerance, dy: -tolerance)
        guard allowed.contains(raw) else { return fallback }
        let clamped = raw.intersection(line.rect.insetBy(dx: -2, dy: -2))
        return clamped.isNull || clamped.width < 0.5 ? fallback : clamped
    }

    func characterIndex(inLine lineIndex: Int, at point: CGPoint) -> Int {
        guard lines.indices.contains(lineIndex) else { return 0 }
        let count = lines[lineIndex].text.count
        guard count > 0 else { return 0 }
        var result = 0
        for index in 0..<count {
            let rect = characterRect(inLine: lineIndex, at: index)
            if point.x < rect.midX { return index }
            result = index + 1
        }
        return result
    }

    func makeRange(anchor: (line: Int, character: Int), focus: (line: Int, character: Int)) -> TextSelectionRange {
        let anchorBeforeFocus = anchor.line < focus.line
            || (anchor.line == focus.line && anchor.character <= focus.character)
        let start = anchorBeforeFocus ? anchor : focus
        let end = anchorBeforeFocus ? focus : anchor
        return TextSelectionRange(
            startLine: start.line,
            startCharacter: start.character,
            endLine: end.line,
            endCharacter: end.character
        )
    }

    func selectionRects(_ range: TextSelectionRange) -> [CGRect] {
        guard range.startLine >= 0, range.endLine < lines.count else { return [] }
        var rects: [CGRect] = []
        for lineIndex in range.startLine...range.endLine {
            let line = lines[lineIndex]
            let lower = lineIndex == range.startLine ? range.startCharacter : 0
            let upper = lineIndex == range.endLine ? range.endCharacter : line.text.count
            guard upper > lower else { continue }
            var union: CGRect?
            for index in lower..<upper {
                let rect = characterRect(inLine: lineIndex, at: index)
                union = union.map { $0.union(rect) } ?? rect
            }
            if let union {
                // Never let a highlight escape its own line.
                rects.append(union.intersection(line.rect.insetBy(dx: -2, dy: -2)))
            }
        }
        return rects
    }

    func text(in range: TextSelectionRange) -> String {
        guard range.startLine >= 0, range.endLine < lines.count else { return "" }
        var parts: [String] = []
        for lineIndex in range.startLine...range.endLine {
            let line = lines[lineIndex]
            let lower = max(0, min(lineIndex == range.startLine ? range.startCharacter : 0, line.text.count))
            let upper = max(0, min(lineIndex == range.endLine ? range.endCharacter : line.text.count, line.text.count))
            guard upper > lower else { continue }
            let start = line.text.index(line.text.startIndex, offsetBy: lower)
            let end = line.text.index(line.text.startIndex, offsetBy: upper)
            parts.append(String(line.text[start..<end]))
        }
        return parts.joined(separator: "\n")
    }

    func contains(_ range: TextSelectionRange) -> Bool {
        guard !lines.isEmpty else { return false }
        return range.startLine >= 0 && range.endLine < lines.count
    }
}
