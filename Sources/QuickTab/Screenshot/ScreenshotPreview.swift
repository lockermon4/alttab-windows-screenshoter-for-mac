import AppKit

final class ScreenshotPreview: NSPanel {
    var onEdit: (() -> Void)?
    var onDismiss: (() -> Void)?

    init(image: CGImage, screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = NSSize(width: 188, height: 128)
        let frame = CGRect(x: visible.maxX - size.width - 16, y: visible.minY + 16,
                           width: size.width, height: size.height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.98).cgColor
        container.layer?.cornerRadius = 9

        let title = NSLocalizedString("Click to edit screenshot", comment: "")
        let edit = PreviewButton(image: NSImage(cgImage: image, size: .zero), target: self, action: #selector(editClicked))
        edit.frame = container.bounds.insetBy(dx: 4, dy: 4)
        edit.imageScaling = .scaleProportionallyUpOrDown
        edit.isBordered = false
        edit.toolTip = title
        edit.setAccessibilityLabel(title)
        container.addSubview(edit)

        let closeTitle = NSLocalizedString("Dismiss screenshot preview", comment: "")
        let close = PreviewButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: closeTitle) ?? NSImage(),
                                  target: self, action: #selector(dismissClicked))
        close.frame = CGRect(x: size.width - 28, y: size.height - 28, width: 24, height: 24)
        close.isBordered = false
        close.toolTip = closeTitle
        close.contentTintColor = .white
        close.wantsLayer = true
        close.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        close.layer?.cornerRadius = 12
        container.addSubview(close)
        contentView = container
    }

    @objc private func editClicked() { onEdit?() }
    @objc private func dismissClicked() { onDismiss?() }
}

private final class PreviewButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
