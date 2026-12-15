import AppKit

/// The overlay shares the editor's flipped coordinates and scroll magnification.
final class TextSelectionView: NSView {
    private struct Token {
        let line: Int
        let text: String
        let frame: CGRect
    }
    private var tokens = [Token]()
    private var anchor: Int?
    private var range: ClosedRange<Int>? {
        didSet {
            guard range != oldValue else { return }
            needsDisplay = true
            onChange?(range != nil)
        }
    }
    var onExit: (() -> Void)?
    var onChange: ((Bool) -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    func load(_ lines: [ShotText.Line], imageRect: CGRect) {
        range = nil
        anchor = nil
        tokens.removeAll()
        for (i, line) in lines.enumerated() {
            for word in line.words {
                let b = word.box
                let rect = CGRect(x: imageRect.minX + b.minX * imageRect.width,
                                  y: imageRect.minY + (1 - b.maxY) * imageRect.height,
                                  width: b.width * imageRect.width, height: b.height * imageRect.height)
                tokens.append(Token(line: i, text: word.text, frame: rect))
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, token) in tokens.enumerated() where token.frame.intersects(dirtyRect) {
            let selected = range?.contains(i) == true
            NSColor.systemBlue.withAlphaComponent(selected ? 0.42 : 0.07).setFill()
            NSBezierPath(roundedRect: token.frame.insetBy(dx: -1, dy: -1), xRadius: 2, yRadius: 2).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        anchor = tokens.firstIndex { $0.frame.insetBy(dx: -2, dy: -2).contains(point) }
        range = anchor.map { $0...$0 }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let p = convert(event.locationInWindow, from: nil)
        var best = CGFloat.infinity
        var end = anchor
        for (i, token) in tokens.enumerated() {
            let r = token.frame
            let dx = max(0, r.minX - p.x, p.x - r.maxX)
            let dy = max(0, r.minY - p.y, p.y - r.maxY)
            let distance = dx * dx + 9 * dy * dy
            if distance < best { best = distance; end = i }
            if distance == 0 { break }
        }
        range = min(anchor, end)...max(anchor, end)
        autoscroll(with: event)
    }

    var selectedText: String {
        guard let range else { return "" }
        var result = ""
        for i in range {
            if i != range.lowerBound { result += tokens[i-1].line == tokens[i].line ? " " : "\n" }
            result += tokens[i].text
        }
        return result
    }

    func copyWords() {
        guard range != nil else { return }
        if Clipboard.copy(selectedText) { Toast.show(NSLocalizedString("Copied", comment: "")) }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { onExit?(); return true }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        switch event.keyCode {
        case 8: copyWords()
        case 0: if !tokens.isEmpty { range = 0...(tokens.count - 1) }
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }
}
