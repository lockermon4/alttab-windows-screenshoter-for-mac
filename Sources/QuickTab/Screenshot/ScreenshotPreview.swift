import AppKit

final class ScreenshotPreview: NSPanel {
    struct Shot {
        let image: CGImage
        let scale: CGFloat
    }

    var onEdit: ((Shot) -> Void)?
    var onDismiss: (() -> Void)?
    private let area: CGRect
    private var shots: [Shot] = []
    private var expanded = false
    private var timer: Timer?
    private let card = CGSize(width: 188, height: 128)
    private let step: CGFloat = 138
    private let stack = HoverStack()

    init(screen: NSScreen) {
        area = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = stack
        stack.onHover = { [weak self] inside in self?.hover(inside) }
    }

    func push(_ shot: Shot) {
        shots.insert(shot, at: 0)
        let limit = min(5, max(1, Int(area.height / step)))
        shots = Array(shots.prefix(limit))
        resume()
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        orderOut(nil)
    }

    func resume() {
        expanded = false
        layoutCards()
        orderFrontRegardless()
        hover(frame.contains(NSEvent.mouseLocation))
    }

    private func hover(_ inside: Bool) {
        guard isVisible else { return }
        timer?.invalidate()
        timer = nil
        let unfold = inside && shots.count > 1
        if unfold != expanded {
            expanded = unfold
            layoutCards()
        }
        if !inside {
            timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
                guard let self else { return }
                if self.frame.contains(NSEvent.mouseLocation) { self.hover(true) }
                else { self.onDismiss?() }
            }
        }
    }

    private func layoutCards() {
        stack.subviews.forEach { $0.removeFromSuperview() }
        let count = expanded ? shots.count : min(3, shots.count)
        let rise = expanded ? step : 6
        let height = card.height + CGFloat(count - 1) * rise
        setFrame(CGRect(x: area.maxX - card.width, y: area.minY, width: card.width, height: height), display: false)
        for i in (0..<count).reversed() {
            let inset: CGFloat = expanded ? 0 : CGFloat(i) * 6
            let rect = CGRect(x: inset, y: CGFloat(i) * rise, width: card.width - inset * 2, height: card.height)
            let tile = NSView(frame: rect)
            tile.wantsLayer = true
            tile.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.98).cgColor
            tile.layer?.cornerRadius = 11
            tile.layer?.borderWidth = 1
            tile.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
            stack.addSubview(tile)
            guard expanded || i == 0 else { continue }
            let edit = PreviewButton(image: NSImage(cgImage: shots[i].image, size: .zero), target: self, action: #selector(editClicked(_:)))
            edit.frame = tile.bounds.insetBy(dx: 5, dy: 5)
            edit.tag = i
            edit.imageScaling = .scaleProportionallyUpOrDown
            edit.isBordered = false
            edit.setAccessibilityLabel(NSLocalizedString("Click to edit screenshot", comment: ""))
            tile.addSubview(edit)
            let title = NSLocalizedString("Dismiss screenshot preview", comment: "")
            let close = PreviewButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: title) ?? NSImage(),
                                      target: self, action: #selector(dismissClicked(_:)))
            close.frame = CGRect(x: card.width - 29, y: card.height - 29, width: 24, height: 24)
            close.tag = i
            close.isBordered = false
            close.contentTintColor = .white
            close.wantsLayer = true
            close.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
            close.layer?.cornerRadius = 12
            tile.addSubview(close)
            if !expanded && shots.count > 1 {
                let badge = NSTextField(labelWithString: "\(shots.count)")
                badge.frame = CGRect(x: 7, y: 7, width: 24, height: 20)
                badge.alignment = .center
                badge.textColor = .white
                badge.font = .boldSystemFont(ofSize: 13)
                badge.wantsLayer = true
                badge.layer?.backgroundColor = NSColor.systemBlue.cgColor
                badge.layer?.cornerRadius = 8
                tile.addSubview(badge)
            }
            if expanded && i > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let slide = CABasicAnimation(keyPath: "transform.translation.y")
                slide.fromValue = -18
                slide.toValue = 0
                slide.duration = 0.15
                tile.layer?.add(slide, forKey: "unfold")
            }
        }
    }

    @objc private func editClicked(_ sender: NSButton) {
        guard shots.indices.contains(sender.tag) else { return }
        let shot = shots[sender.tag]
        dismissClicked(sender)
        onEdit?(shot)
    }

    @objc private func dismissClicked(_ sender: NSButton) {
        guard shots.indices.contains(sender.tag) else { return }
        shots.remove(at: sender.tag)
        if shots.isEmpty { onDismiss?() }
        else {
            layoutCards()
            hover(frame.contains(NSEvent.mouseLocation))
        }
    }
}

private final class HoverStack: NSView {
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

private final class PreviewButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
