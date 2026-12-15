import AppKit
import SwiftUI

/// Окно со стоп-кадром одного монитора.
final class ScreenshotOverlayWindow: NSWindow, NSWindowDelegate {
    let overlayView: ScreenshotOverlayView
    var onClose: ((ScreenshotOverlayWindow) -> Void)?
    var restoreFocusOnClose = true

    init(screen: NSScreen, image: CGImage, controller: ScreenshotController) {
        let size = screen.frame.size
        overlayView = ScreenshotOverlayView(frame: CGRect(origin: .zero, size: size), image: image, controller: controller)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = canvas(with: image)
    }

    init(editorImage image: CGImage, scale: CGFloat, screen: NSScreen, controller: ScreenshotController) {
        let visible = screen.visibleFrame
        let inset: CGFloat = 16
        let zoomBarHeight: CGFloat = 36
        let natural = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, max(1, visible.width - 64) / natural.width,
                      max(1, visible.height - 164) / natural.height)
        let displayed = CGSize(width: natural.width * fit, height: natural.height * fit)
        let canvasSize = CGSize(width: max(min(680, visible.width - 32), displayed.width + inset * 2),
                                height: max(80, displayed.height + inset * 2))
        let imageRect = CGRect(x: (canvasSize.width - displayed.width) / 2,
                               y: (canvasSize.height - displayed.height) / 2,
                               width: displayed.width, height: displayed.height)
        overlayView = ScreenshotOverlayView(frame: CGRect(origin: .zero, size: canvasSize), image: image,
                                            controller: controller, editorImageRect: imageRect, originalScale: scale)
        let toolbar = overlayView.toolbar
        let footerHeight = toolbar.frame.height + 8
        let size = CGSize(width: canvasSize.width, height: canvasSize.height + footerHeight + zoomBarHeight)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
        super.init(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = NSLocalizedString("Screenshot Editor", comment: "")
        backgroundColor = NSColor(white: 0.16, alpha: 1)
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self

        let root = NSView(frame: CGRect(origin: .zero, size: size))
        let scroll = NSScrollView(frame: CGRect(x: 0, y: footerHeight, width: canvasSize.width, height: canvasSize.height))
        scroll.scrollerStyle = .overlay
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 8
        scroll.documentView = canvas(with: image)
        root.addSubview(scroll)
        editorScrollView = scroll

        toolbar.setFrameOrigin(CGPoint(x: max(0, (size.width - toolbar.frame.width) / 2), y: 4))
        root.addSubview(toolbar)
        let scanTitle = NSLocalizedString("Scan QR", comment: "")
        let qr = NSButton(image: NSImage(systemSymbolName: "qrcode.viewfinder", accessibilityDescription: scanTitle) ?? NSImage(),
                          target: self, action: #selector(scanQR))
        qr.toolTip = scanTitle
        let frameMenu = NSPopUpButton(frame: .zero, pullsDown: true)
        frameMenu.addItems(withTitles: ["Frame…", "Violet gradient", "Graphite", "Pearl"].map { NSLocalizedString($0, comment: "") })
        frameMenu.target = self
        frameMenu.action = #selector(addFrame(_:))
        let tools = NSStackView(views: [qr, frameMenu])
        let redact = NSButton(title: NSLocalizedString("Redact", comment: ""), target: self, action: #selector(redactText(_:)))
        redact.toolTip = NSLocalizedString("Hide lines with emails, phone numbers, cards and passwords", comment: "")
        tools.addArrangedSubview(redact)
        if #available(macOS 14.4, *) {
            let translate = NSHostingView(rootView: TranslateShot { [weak self] in self?.overlayView.editedImage() })
            tools.addArrangedSubview(translate)
        }
        let select = NSButton(image: NSImage(systemSymbolName: "text.cursor", accessibilityDescription: NSLocalizedString("Select text", comment: "")) ?? NSImage(),
                              target: self, action: #selector(toggleTextSelection))
        select.toolTip = NSLocalizedString("Select text", comment: "")
        select.setButtonType(.pushOnPushOff)
        tools.addArrangedSubview(select)
        textButton = select
        editorTools = tools
        tools.setFrameSize(tools.fittingSize)
        tools.setFrameOrigin(CGPoint(x: 12, y: size.height - (zoomBarHeight + tools.frame.height) / 2))
        root.addSubview(tools)
        let zoomBar = makeZoomBar()
        zoomBar.setFrameOrigin(CGPoint(x: size.width - zoomBar.frame.width - 12,
                                       y: size.height - (zoomBarHeight + zoomBar.frame.height) / 2))
        root.addSubview(zoomBar)
        contentView = root
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateZoomLabel),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        updateZoomLabel()
        overlayView.selectAll()
    }

    private weak var textButton: NSButton?
    private weak var editorTools: NSStackView?
    private var selectionLayer: TextSelectionView?
    private var recognized: (revision: Int, lines: [ShotText.Line])?
    private var readingRevision: Int?
    private let selectionBar = NSStackView()
    private let selectionHint = NSTextField(labelWithString: "")
    private lazy var copySelection = NSButton(title: NSLocalizedString("Copy", comment: ""), target: self, action: #selector(copyWords))

    @objc private func toggleTextSelection() {
        if let layer = selectionLayer {
            layer.removeFromSuperview()
            selectionLayer = nil
            selectionBar.removeFromSuperview()
            overlayView.toolbar.isHidden = false
            editorTools?.isHidden = false
            textButton?.state = .off
            makeFirstResponder(overlayView)
            return
        }
        guard let document = editorScrollView?.documentView else { return }
        overlayView.setTool(nil)
        let revision = overlayView.editRevision
        let layer = TextSelectionView(frame: document.bounds)
        selectionLayer = layer
        layer.onExit = { [weak self] in self?.toggleTextSelection() }
        layer.onChange = { [weak self] hasSelection in self?.copySelection.isEnabled = hasSelection }
        document.addSubview(layer)
        makeFirstResponder(layer)
        overlayView.toolbar.isHidden = true
        editorTools?.isHidden = true
        selectionHint.stringValue = NSLocalizedString("Recognizing text…", comment: "")
        copySelection.isEnabled = false
        if selectionBar.arrangedSubviews.isEmpty {
            selectionBar.addArrangedSubview(selectionHint)
            selectionBar.addArrangedSubview(copySelection)
            selectionBar.addArrangedSubview(NSButton(title: NSLocalizedString("Done", comment: ""), target: self, action: #selector(toggleTextSelection)))
        }
        selectionBar.frame = CGRect(x: 12, y: 4, width: document.bounds.width - 24, height: overlayView.toolbar.frame.height)
        contentView?.addSubview(selectionBar)
        if let recognized, recognized.revision == revision {
            showWords(recognized.lines)
            return
        }
        guard readingRevision != revision else { return }
        guard let image = overlayView.editedImage() else { toggleTextSelection(); return }
        readingRevision = revision
        ShotText.read(image, multilingual: true, includeWords: true) { [weak self] lines in
            guard let self, self.readingRevision == revision else { return }
            self.readingRevision = nil
            guard self.overlayView.editRevision == revision, self.isVisible else { return }
            if !lines.isEmpty { self.recognized = (revision, lines) }
            self.showWords(lines)
        }
    }

    private func showWords(_ lines: [ShotText.Line]) {
        selectionLayer?.load(lines, imageRect: overlayView.imageRect)
        selectionHint.stringValue = NSLocalizedString(lines.isEmpty ? "No text found" : "Drag to select · ⌘C to copy · Esc to finish", comment: "")
    }

    @objc private func copyWords() { selectionLayer?.copyWords() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let layer = selectionLayer, layer.handleKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private var editorScrollView: NSScrollView?
    private var zoomLabel: NSButton?

    func windowWillClose(_ notification: Notification) {
        onClose?(self)
    }

    private func canvas(with image: CGImage) -> NSView {
        let size = overlayView.frame.size
        let rect = overlayView.imageRect
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        let bg = NSView(frame: CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height))
        bg.wantsLayer = true
        bg.layer?.contents = image
        bg.layer?.contentsGravity = .resize
        bg.autoresizingMask = [.width, .height]
        container.addSubview(bg)
        overlayView.autoresizingMask = [.width, .height]
        container.addSubview(overlayView)
        return container
    }

    @objc private func redactText(_ button: NSButton) {
        guard let image = overlayView.editedImage() else { return }
        button.isEnabled = false
        textButton?.isEnabled = false
        ShotText.read(image) { [weak self, weak button] lines in
            button?.isEnabled = true
            self?.textButton?.isEnabled = true
            guard let self, self.isVisible else { return }
            let boxes = lines.filter { ShotText.sensitive($0.text) }.map(\.box)
            guard !boxes.isEmpty else {
                Toast.show(NSLocalizedString("No sensitive lines detected. Check the image.", comment: ""))
                return
            }
            self.overlayView.redact(boxes)
            Toast.show(NSLocalizedString("Check the masked lines before copying. Undo with ⌘Z.", comment: ""))
        }
    }

    @objc private func scanQR() {
        if let image = overlayView.editedImage() { ImageTools.scanQR(image, in: self) }
    }

    @objc private func addFrame(_ menu: NSPopUpButton) {
        guard menu.indexOfSelectedItem > 0, let image = overlayView.editedImage(),
              let result = ImageTools.framed(image, style: menu.indexOfSelectedItem - 1) else { return }
        ScreenshotController.shared.edit(result)
    }

    private func makeZoomBar() -> NSStackView {
        let out = NSButton(title: "−", target: self, action: #selector(zoomOut))
        let reset = NSButton(title: "100%", target: self, action: #selector(resetZoom))
        let zoomIn = NSButton(title: "+", target: self, action: #selector(increaseZoom))
        out.toolTip = NSLocalizedString("Zoom out (⌘−)", comment: "")
        reset.toolTip = NSLocalizedString("Reset zoom (⌘0)", comment: "")
        zoomIn.toolTip = NSLocalizedString("Zoom in (⌘+)", comment: "")
        for button in [out, reset, zoomIn] {
            button.setAccessibilityLabel(button.toolTip)
            button.bezelStyle = .rounded
        }
        reset.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        reset.widthAnchor.constraint(equalToConstant: 65).isActive = true
        zoomLabel = reset
        let bar = NSStackView(views: [out, reset, zoomIn])
        bar.spacing = 4
        bar.setFrameSize(bar.fittingSize)
        return bar
    }

    @objc func zoomOut() { setZoom(factor: 0.8) }
    @objc func increaseZoom() { setZoom(factor: 1.25) }
    @objc func resetZoom() {
        editorScrollView?.magnification = 1
        updateZoomLabel()
    }

    private func setZoom(factor: CGFloat) {
        guard let scroll = editorScrollView else { return }
        let visible = scroll.documentVisibleRect
        let zoom = min(scroll.maxMagnification, max(scroll.minMagnification, scroll.magnification * factor))
        scroll.setMagnification(zoom, centeredAt: CGPoint(x: visible.midX, y: visible.midY))
        updateZoomLabel()
    }

    @objc private func updateZoomLabel() {
        guard let zoom = editorScrollView?.magnification else { return }
        zoomLabel?.title = "\(Int((zoom * 100).rounded()))%"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Выделение, рисование, лупа. Координаты — точки, начало в левом верхнем углу (isFlipped).
final class ScreenshotOverlayView: NSView, NSTextFieldDelegate {
    enum Tool {
        case pen, line, arrow, rect, ellipse, marker, text, pixelate, blur, erase, eraser, redact

        var isImageEffect: Bool { self == .pixelate || self == .blur || self == .erase }
        var usesRectangle: Bool { self == .rect || self == .ellipse || isImageEffect }
    }
    enum Handle: CaseIterable { case tl, t, tr, r, br, b, bl, l }
    private enum Mode { case none, selecting, moving, resizing, drawing, erasing }
    private enum UndoStep { case draw, erase([Shape]) }

    struct Shape {
        var tool: Tool
        var color: NSColor
        var width: CGFloat
        var points: [CGPoint]
        var text = ""
        var patch: CGImage?
        var patchRect: CGRect = .zero
        var patchPixels: CGRect?
        var masks: [CGRect] = []

        var textAttributes: [NSAttributedString.Key: Any] {
            [.font: NSFont.boldSystemFont(ofSize: 14 + width * 3), .foregroundColor: color]
        }

        var rect: CGRect {
            guard let a = points.first, let b = points.last else { return .zero }
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
    }

    static let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
    static let widths: [CGFloat] = [2, 4, 8]

    let image: CGImage
    let imageRect: CGRect
    let scale: CGFloat
    private let outputScale: CGFloat
    private let isEditor: Bool
    private unowned let controller: ScreenshotController

    private(set) var sel: CGRect = .zero
    private var mode: Mode = .none
    private var handle: Handle = .br
    private var dragStart: CGPoint = .zero
    private var dragOrig: CGRect = .zero
    private(set) var tool: Tool?
    private(set) var colorIndex = 0
    private(set) var widthIndex = 1
    private(set) var editRevision = 0
    private var shapes: [Shape] = [] {
        didSet { editRevision &+= 1 }
    }
    private var undoSteps: [UndoStep] = []
    private var erasedFrom: [Shape]?
    private var current: Shape?
    private var mouse: CGPoint = CGPoint(x: -1000, y: -1000)
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero
    let toolbar = ScreenshotToolbar()

    var color: NSColor { Self.colors[colorIndex] }
    var lineWidth: CGFloat { Self.widths[widthIndex] }

    init(frame: CGRect, image: CGImage, controller: ScreenshotController,
         editorImageRect: CGRect? = nil, originalScale: CGFloat? = nil) {
        self.image = image
        self.controller = controller
        isEditor = editorImageRect != nil
        imageRect = editorImageRect ?? CGRect(origin: .zero, size: frame.size)
        scale = CGFloat(image.width) / imageRect.width
        outputScale = originalScale ?? scale
        super.init(frame: frame)
        wantsLayer = true
        toolbar.overlay = self
        toolbar.isHidden = true
        if !isEditor { addSubview(toolbar) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let w = window else { return }
        mouse = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        w.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // MARK: - Рисование

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.42).cgColor)
        if sel.isEmpty {
            ctx.fill(bounds)
        } else {
            if !isEditor {
                ctx.addRect(bounds)
                ctx.addRect(sel)
                ctx.fillPath(using: .evenOdd)
            }

            ctx.saveGState()
            ctx.clip(to: sel)
            drawShapes(shapes + (current.map { [$0] } ?? []), ctx: ctx)
            ctx.restoreGState()

            guard !isEditor else { return }
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(sel.insetBy(dx: 0.5, dy: 0.5))
            for h in Handle.allCases {
                let p = point(h)
                let r = CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(r)
                ctx.stroke(r)
            }
            drawSizeLabel()
        }
        if sel.isEmpty || mode == .selecting {
            drawLoupe(ctx)
        }
    }

    private func drawSizeLabel() {
        let text = "\(Int((sel.width * scale).rounded())) × \(Int((sel.height * scale).rounded()))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        let y = sel.minY > 26 ? sel.minY - 24 : sel.minY + 4
        let box = CGRect(x: sel.minX, y: y, width: sz.width + 12, height: 20)
        NSColor(white: 0.12, alpha: 0.88).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        str.draw(at: CGPoint(x: box.minX + 6, y: box.minY + (20 - sz.height) / 2))
    }

    func drawShapes(_ list: [Shape], ctx: CGContext) {
        for s in list {
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(s.color.cgColor)
            ctx.setFillColor(s.color.cgColor)
            ctx.setLineWidth(s.width)
            let a = s.points.first ?? .zero
            let b = s.points.last ?? .zero
            switch s.tool {
            case .pen:
                strokePath(s.points, ctx: ctx)
            case .marker:
                ctx.setBlendMode(.multiply)
                ctx.setStrokeColor(s.color.withAlphaComponent(0.45).cgColor)
                ctx.setLineWidth(s.width * 5)
                ctx.setLineCap(.butt)
                strokePath(s.points, ctx: ctx)
            case .line:
                ctx.move(to: a)
                ctx.addLine(to: b)
                ctx.strokePath()
            case .arrow:
                drawArrow(from: a, to: b, width: s.width, ctx: ctx)
            case .rect:
                ctx.stroke(s.rect)
            case .ellipse:
                ctx.strokeEllipse(in: s.rect)
            case .text:
                NSAttributedString(string: s.text, attributes: s.textAttributes)
                    .draw(at: CGPoint(x: a.x + 2, y: a.y + 1))
            case .pixelate, .blur, .erase:
                if let patch = s.patch {
                    if s.tool == .pixelate { ctx.interpolationQuality = .none }
                    drawUpright(patch, in: s.patchRect, ctx: ctx)
                } else {
                    ctx.setStrokeColor(NSColor.white.cgColor)
                    ctx.interpolationQuality = .none
                    ctx.setLineWidth(1)
                    ctx.setLineDash(phase: 0, lengths: [5, 3])
                    ctx.stroke(s.rect)
                }
            case .redact:
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fill(s.masks)
            case .eraser:
                break
            }
            ctx.restoreGState()
        }
    }

    private func strokePath(_ pts: [CGPoint], ctx: CGContext) {
        guard let first = pts.first else { return }
        ctx.move(to: first)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        if pts.count == 1 { ctx.addLine(to: first) }
        ctx.strokePath()
    }

    private func drawArrow(from a: CGPoint, to b: CGPoint, width w: CGFloat, ctx: CGContext) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1 else { return }
        let ux = dx / len, uy = dy / len
        let size = 10 + w * 3
        let left = CGPoint(x: b.x - ux * size - uy * size * 0.5, y: b.y - uy * size + ux * size * 0.5)
        let right = CGPoint(x: b.x - ux * size + uy * size * 0.5, y: b.y - uy * size - ux * size * 0.5)
        let base = CGPoint(x: b.x - ux * size * 0.8, y: b.y - uy * size * 0.8)
        ctx.move(to: a)
        ctx.addLine(to: base)
        ctx.strokePath()
        ctx.move(to: b)
        ctx.addLine(to: left)
        ctx.addLine(to: right)
        ctx.closePath()
        ctx.fillPath()
    }

    /// Нарисовать CGImage «правильной стороной вверх» в контексте с осью Y вниз.
    private func drawUpright(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private func pixelRect(_ r: CGRect) -> CGRect {
        guard !r.isNull, !r.isEmpty else { return .null }
        return CGRect(x: (r.minX - imageRect.minX) * scale, y: (r.minY - imageRect.minY) * scale,
               width: r.width * scale, height: r.height * scale)
            .integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    // MARK: - Лупа и цвет под курсором

    private func pixelUnderMouse() -> (x: Int, y: Int) {
        (min(max(0, Int((mouse.x - imageRect.minX) * scale)), image.width - 1),
         min(max(0, Int((mouse.y - imageRect.minY) * scale)), image.height - 1))
    }

    private func hexColor(x: Int, y: Int) -> String {
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return "#000000" }
        var buf = [UInt8](repeating: 0, count: 4)
        buf.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return String(format: "#%02X%02X%02X", buf[0], buf[1], buf[2])
    }

    private let loupeSize: CGFloat = 120
    private let loupeCells = 15

    private func loupeFrame(at m: CGPoint) -> CGRect {
        var lx = m.x + 20, ly = m.y + 20
        if lx + loupeSize > bounds.maxX { lx = m.x - 20 - loupeSize }
        if ly + loupeSize + 40 > bounds.maxY { ly = m.y - 20 - loupeSize - 40 }
        return CGRect(x: lx, y: ly, width: loupeSize, height: loupeSize + 38)
    }

    private func drawLoupe(_ ctx: CGContext) {
        guard bounds.contains(mouse) else { return }
        let frame = loupeFrame(at: mouse)
        let target = CGRect(x: frame.minX, y: frame.minY, width: loupeSize, height: loupeSize)
        let (px, py) = pixelUnderMouse()
        let half = loupeCells / 2
        let cell = loupeSize / CGFloat(loupeCells)

        ctx.saveGState()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(target)
        let src = CGRect(x: px - half, y: py - half, width: loupeCells, height: loupeCells)
        let clipped = src.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if !clipped.isNull, let crop = image.cropping(to: clipped) {
            let t = CGRect(x: target.minX + (clipped.minX - src.minX) * cell,
                           y: target.minY + (clipped.minY - src.minY) * cell,
                           width: clipped.width * cell, height: clipped.height * cell)
            ctx.interpolationQuality = .none
            drawUpright(crop, in: t, ctx: ctx)
        }
        let c = CGRect(x: target.minX + cell * CGFloat(half), y: target.minY + cell * CGFloat(half), width: cell, height: cell)
        ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(cell)
        ctx.strokeLineSegments(between: [
            CGPoint(x: target.minX, y: c.midY), CGPoint(x: c.minX, y: c.midY),
            CGPoint(x: c.maxX, y: c.midY), CGPoint(x: target.maxX, y: c.midY),
            CGPoint(x: c.midX, y: target.minY), CGPoint(x: c.midX, y: c.minY),
            CGPoint(x: c.midX, y: c.maxY), CGPoint(x: c.midX, y: target.maxY),
        ])
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(c)
        ctx.stroke(target)

        let info = CGRect(x: target.minX, y: target.maxY, width: loupeSize, height: 38)
        ctx.setFillColor(NSColor(white: 0.12, alpha: 0.92).cgColor)
        ctx.fill(info)
        ctx.restoreGState()

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let str = NSAttributedString(string: "\(px), \(py)\n\(hexColor(x: px, y: py))   " + NSLocalizedString("C — copy", comment: ""),
                                     attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
                                                  .foregroundColor: NSColor.white, .paragraphStyle: para])
        str.draw(in: info.insetBy(dx: 2, dy: 4))
    }

    // MARK: - Геометрия выделения

    private func point(_ h: Handle) -> CGPoint {
        switch h {
        case .tl: return CGPoint(x: sel.minX, y: sel.minY)
        case .t: return CGPoint(x: sel.midX, y: sel.minY)
        case .tr: return CGPoint(x: sel.maxX, y: sel.minY)
        case .r: return CGPoint(x: sel.maxX, y: sel.midY)
        case .br: return CGPoint(x: sel.maxX, y: sel.maxY)
        case .b: return CGPoint(x: sel.midX, y: sel.maxY)
        case .bl: return CGPoint(x: sel.minX, y: sel.maxY)
        case .l: return CGPoint(x: sel.minX, y: sel.midY)
        }
    }

    private func hitHandle(_ p: CGPoint) -> Handle? {
        guard !sel.isEmpty else { return nil }
        return Handle.allCases.first { h in
            let q = point(h)
            return abs(q.x - p.x) <= 7 && abs(q.y - p.y) <= 7
        }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
    }

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    // MARK: - Мышь

    override func mouseDown(with e: NSEvent) {
        let p = clamp(convert(e.locationInWindow, from: nil))
        mouse = p
        if e.clickCount == 2 && tool == nil && sel.contains(p) {
            finish(.copy)
            return
        }
        if isEditor && (tool == nil || !imageRect.contains(p)) { return }
        commitText()
        controller.focus(self)

        if !sel.isEmpty, let t = tool {
            if t == .text {
                startText(at: p)
            } else if t == .eraser {
                mode = .erasing
                dragStart = p
                eraseAnnotations(at: p)
            } else {
                current = Shape(tool: t, color: color, width: lineWidth, points: [p])
                mode = .drawing
            }
            return
        }

        if let h = hitHandle(p) {
            mode = .resizing
            handle = h
        } else if !sel.isEmpty && sel.contains(p) {
            mode = .moving
            NSCursor.closedHand.set()
        } else {
            shapes.removeAll()
            undoSteps.removeAll()
            mode = .selecting
            sel = CGRect(origin: p, size: .zero)
        }
        dragStart = p
        dragOrig = sel
        layoutToolbar()
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        let p = clamp(convert(e.locationInWindow, from: nil))
        mouse = p
        switch mode {
        case .selecting:
            sel = rect(dragStart, p)
        case .moving:
            var r = dragOrig.offsetBy(dx: p.x - dragStart.x, dy: p.y - dragStart.y)
            r.origin.x = min(max(0, r.minX), bounds.width - r.width)
            r.origin.y = min(max(0, r.minY), bounds.height - r.height)
            sel = r
        case .resizing:
            var minX = dragOrig.minX, maxX = dragOrig.maxX, minY = dragOrig.minY, maxY = dragOrig.maxY
            if [.tl, .l, .bl].contains(handle) { minX = p.x }
            if [.tr, .r, .br].contains(handle) { maxX = p.x }
            if [.tl, .t, .tr].contains(handle) { minY = p.y }
            if [.bl, .b, .br].contains(handle) { maxY = p.y }
            sel = rect(CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: maxY))
        case .drawing:
            guard var c = current else { break }
            if c.tool == .pen || c.tool == .marker {
                c.points.append(p)
            } else {
                var q = p
                if e.modifierFlags.contains(.shift), let a = c.points.first {
                    let dx = p.x - a.x, dy = p.y - a.y
                    if c.tool.usesRectangle {
                        let d = max(abs(dx), abs(dy))
                        q = CGPoint(x: a.x + (dx >= 0 ? d : -d), y: a.y + (dy >= 0 ? d : -d))
                    } else {
                        // линии и стрелки — шаг 45°
                        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
                        let len = hypot(dx, dy)
                        q = CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
                    }
                }
                if c.points.count == 1 { c.points.append(q) } else { c.points[c.points.count - 1] = q }
            }
            current = c
        case .erasing:
            eraseAnnotations(at: p)
        case .none:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        if mode == .drawing, var c = current {
            current = nil
            if c.points.count > 1 {
                if !c.tool.isImageEffect || applyImageEffect(to: &c, over: shapes) { append(c) }
                else { NSSound.beep() }
            }
        }
        if mode == .erasing {
            eraseAnnotations(at: clamp(convert(e.locationInWindow, from: nil)))
            commitErasure()
        }
        let wasSelecting = mode == .selecting
        if (mode == .selecting || mode == .resizing) && (sel.width < 3 || sel.height < 3) {
            sel = .zero
        }
        mode = .none
        if wasSelecting && !sel.isEmpty && ScreenshotSettings.after != .editor && !e.modifierFlags.contains(.option) {
            finish(ScreenshotSettings.after == .save ? .save : .copy)
            return
        }
        layoutToolbar()
        updateCursor()
        needsDisplay = true
    }

    override func mouseMoved(with e: NSEvent) {
        let old = mouse
        mouse = convert(e.locationInWindow, from: nil)
        updateCursor()
        if sel.isEmpty {
            setNeedsDisplay(loupeFrame(at: old).insetBy(dx: -4, dy: -4))
            setNeedsDisplay(loupeFrame(at: mouse).insetBy(dx: -4, dy: -4))
        }
    }

    override func mouseExited(with event: NSEvent) {
        if sel.isEmpty {
            setNeedsDisplay(loupeFrame(at: mouse).insetBy(dx: -4, dy: -4))
            mouse = CGPoint(x: -1000, y: -1000)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if isEditor { setTool(nil) }
        else if sel.isEmpty { cancel() }
        else { resetSelection() }
    }

    private func updateCursor() {
        if !isEditor && !toolbar.isHidden && toolbar.frame.contains(mouse) ||
            isEditor && (!imageRect.contains(mouse) || tool == nil) {
            NSCursor.arrow.set()
        } else if let t = tool, !sel.isEmpty {
            (t == .text ? NSCursor.iBeam : NSCursor.crosshair).set()
        } else if let h = hitHandle(mouse) {
            if h == .l || h == .r { NSCursor.resizeLeftRight.set() }
            else if h == .t || h == .b { NSCursor.resizeUpDown.set() }
            else { NSCursor.crosshair.set() }
        } else if !sel.isEmpty && sel.contains(mouse) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    func resetSelection() {
        commitText()
        sel = .zero
        shapes.removeAll()
        undoSteps.removeAll()
        erasedFrom = nil
        current = nil
        mode = .none
        tool = nil
        toolbar.isHidden = true
        needsDisplay = true
    }

    /// Выделить весь экран сразу (снимок всего экрана в режиме редактора).
    func selectAll() {
        sel = imageRect
        layoutToolbar()
        needsDisplay = true
    }

    // MARK: - Панель инструментов

    private func layoutToolbar() {
        guard !sel.isEmpty, mode == .none else {
            toolbar.isHidden = true
            return
        }
        toolbar.refresh()
        toolbar.isHidden = false
        guard !isEditor else { return }
        let s = toolbar.frame.size
        let x = max(0, min(sel.maxX - s.width, bounds.width - s.width))
        var y = sel.maxY + 8
        if y + s.height > bounds.height {
            y = sel.minY - s.height - 8
            if y < 0 { y = sel.maxY - s.height - 8 }
        }
        toolbar.setFrameOrigin(CGPoint(x: x, y: y))
    }

    func setTool(_ t: Tool?) {
        commitText()
        tool = t
        toolbar.refresh()
        updateCursor()
    }

    func nextColor() {
        colorIndex = (colorIndex + 1) % Self.colors.count
        toolbar.refresh()
    }

    func nextWidth() {
        widthIndex = (widthIndex + 1) % Self.widths.count
        toolbar.refresh()
    }

    func undo() {
        guard mode != .erasing, let step = undoSteps.popLast() else { return }
        switch step {
        case .draw: shapes.removeLast()
        case .erase(let before): shapes = before
        }
        needsDisplay = true
    }

    private func append(_ shape: Shape) {
        shapes.append(shape)
        undoSteps.append(.draw)
    }

    private func eraseAnnotations(at point: CGPoint) {
        let magnification = enclosingScrollView?.magnification ?? 1
        let radius = 7 / magnification
        let start = dragStart
        let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
        let count = max(1, Int(ceil(hypot(delta.x, delta.y) / radius)))
        let samples = (0...count).map { step in
            let t = CGFloat(step) / CGFloat(count)
            return CGPoint(x: start.x + delta.x * t, y: start.y + delta.y * t)
        }.filter { sel.contains($0) }
        dragStart = point
        guard !samples.isEmpty else { return }
        let kept = shapes.filter { shape in
            guard let target = annotationHitArea(shape, radius: radius) else { return true }
            return !samples.contains { target.contains($0) }
        }
        guard kept.count != shapes.count else { return }
        if erasedFrom == nil { erasedFrom = shapes }
        shapes = kept
        needsDisplay = true
    }

    private func annotationHitArea(_ shape: Shape, radius: CGFloat) -> CGPath? {
        guard !shape.tool.isImageEffect, let first = shape.points.first else { return nil }
        if shape.tool == .text {
            let size = (shape.text as NSString).size(withAttributes: shape.textAttributes)
            let frame = CGRect(origin: CGPoint(x: first.x + 2, y: first.y + 1), size: size)
            return CGPath(rect: frame.insetBy(dx: -radius, dy: -radius), transform: nil)
        }
        let path = CGMutablePath()
        switch shape.tool {
        case .rect: path.addRect(shape.rect)
        case .ellipse: path.addEllipse(in: shape.rect)
        default:
            path.move(to: first)
            path.addLines(between: shape.points)
        }
        let width = shape.tool == .marker ? shape.width * 5 : shape.width
        let outline = CGMutablePath()
        outline.addPath(path.copy(strokingWithWidth: width + 2 * radius, lineCap: .round, lineJoin: .round, miterLimit: 10))
        if shape.tool == .arrow, let tip = shape.points.last {
            let headRadius = (10 + shape.width * 3) * 0.6 + radius
            outline.addEllipse(in: CGRect(x: tip.x - headRadius, y: tip.y - headRadius,
                                          width: headRadius * 2, height: headRadius * 2))
        }
        return outline
    }

    private func commitErasure() {
        guard let before = erasedFrom else { return }
        erasedFrom = nil
        // Effects contain pixels from earlier edits. Rebuild them without the erased marks.
        var updated: [Shape] = []
        for var shape in shapes {
            if shape.tool.isImageEffect && !applyImageEffect(to: &shape, over: updated) {
                shapes = before
                NSSound.beep()
                return
            }
            updated.append(shape)
        }
        shapes = updated
        undoSteps.append(.erase(before))
    }

    // MARK: - Текст

    private func startText(at p: CGPoint) {
        let size = 14 + lineWidth * 3
        let f = NSTextField(frame: CGRect(x: p.x, y: p.y, width: 320, height: size + 8))
        f.font = .boldSystemFont(ofSize: size)
        f.textColor = color
        f.backgroundColor = NSColor.black.withAlphaComponent(0.25)
        f.drawsBackground = true
        f.isBordered = false
        f.focusRingType = .none
        f.placeholderString = NSLocalizedString("Text…", comment: "")
        f.target = self
        f.action = #selector(textEntered)
        f.delegate = self
        addSubview(f)
        window?.makeFirstResponder(f)
        textField = f
        textOrigin = p
    }

    @objc private func textEntered() { commitText() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelText()
            return true
        }
        return false
    }

    private func commitText() {
        guard let f = textField else { return }
        textField = nil
        let s = f.stringValue
        f.removeFromSuperview()
        if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(Shape(tool: .text, color: color, width: lineWidth, points: [textOrigin], text: s))
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func cancelText() {
        guard let f = textField else { return }
        textField = nil
        f.removeFromSuperview()
        window?.makeFirstResponder(self)
    }

    // MARK: - Клавиатура

    private static let toolKeys: [UInt16: Tool] = [
        11: .pen, 37: .line, 0: .arrow, 15: .rect, 14: .ellipse, 46: .marker, 17: .text, 7: .pixelate,
        3: .blur, 5: .erase, 32: .eraser,
    ]

    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        switch e.keyCode {
        case 53: cancel(); return                            // Esc
        case 36, 76: finish(.copy); return                    // Return / Enter
        case 123, 124, 125, 126: nudgeCursor(e); return      // стрелки
        default: break
        }
        if cmd {
            switch e.keyCode {
            case 8: finish(.copy)                             // ⌘C
            case 1: finish(.save)                             // ⌘S
            case 6: undo()                                    // ⌘Z
            case 0: selectAll()                               // ⌘A
            case 24 where isEditor, 69 where isEditor: (window as? ScreenshotOverlayWindow)?.increaseZoom()
            case 27 where isEditor, 78 where isEditor: (window as? ScreenshotOverlayWindow)?.zoomOut()
            case 29 where isEditor, 82 where isEditor: (window as? ScreenshotOverlayWindow)?.resetZoom()
            default: super.keyDown(with: e)
            }
            return
        }
        switch e.keyCode {
        case 8: // C — цвет под курсором
            let (x, y) = pixelUnderMouse()
            controller.copyColor(hexColor(x: x, y: y), from: window)
        case 35: finish(.pin)  // P
        case 31: finish(.ocr)  // O
        case 9: setTool(nil)   // V
        default:
            if !sel.isEmpty, let t = Self.toolKeys[e.keyCode] { setTool(t) }
        }
    }

    private func nudgeCursor(_ e: NSEvent) {
        let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        var d = CGPoint.zero
        switch e.keyCode {
        case 123: d.x = -step
        case 124: d.x = step
        case 125: d.y = step
        default: d.y = -step
        }
        guard let primary = NSScreen.screens.first else { return }
        let loc = NSEvent.mouseLocation
        let old = mouse
        CGWarpMouseCursorPosition(CGPoint(x: loc.x + d.x, y: primary.frame.maxY - loc.y + d.y))
        CGAssociateMouseAndMouseCursorPosition(1)
        mouse = clamp(CGPoint(x: mouse.x + d.x, y: mouse.y + d.y))
        if sel.isEmpty {
            setNeedsDisplay(loupeFrame(at: old).insetBy(dx: -4, dy: -4))
            setNeedsDisplay(loupeFrame(at: mouse).insetBy(dx: -4, dy: -4))
        }
    }

    // MARK: - Готово

    func cancel() {
        controller.close(window)
    }

    func finish(_ how: ScreenshotController.Finish) {
        guard !sel.isEmpty else { return }
        if mode == .erasing { commitErasure() }
        commitText()
        guard let img = render(withShapes: true) else { return }
        let onScreen = isEditor ? sel.intersection(visibleRect) : sel
        var screenRect = convert(onScreen.isEmpty ? visibleRect : onScreen, to: nil)
        if let w = window { screenRect = w.convertToScreen(screenRect) }
        controller.finish(img, scale: outputScale, how: how, screenRect: screenRect, from: window)
    }

    func redact(_ boxes: [CGRect]) {
        let masks = boxes.map { box in
            CGRect(x: imageRect.minX + box.minX * imageRect.width,
                   y: imageRect.minY + (1 - box.maxY) * imageRect.height,
                   width: box.width * imageRect.width, height: box.height * imageRect.height)
                .insetBy(dx: -4, dy: -3).intersection(imageRect)
        }
        append(Shape(tool: .redact, color: .black, width: 1, points: [], masks: masks))
        needsDisplay = true
    }

    func editedImage() -> CGImage? {
        commitText()
        return render(withShapes: true)
    }

    private func render(withShapes: Bool) -> CGImage? {
        renderRegion(pixelRect(sel), shapes: withShapes ? shapes : [])
    }

    private func applyImageEffect(to shape: inout Shape, over earlierShapes: [Shape]) -> Bool {
        let target = shape.patchPixels ?? pixelRect(shape.rect.intersection(sel))
        guard !target.isNull, target.width >= 2, target.height >= 2 else { return false }
        let radius = max(8, min(48, shape.width * 4 * scale))
        let padding: CGFloat
        switch shape.tool {
        case .blur: padding = ceil(radius * 3)
        case .erase: padding = 1
        default: padding = 0
        }
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let region = target.insetBy(dx: -padding, dy: -padding).intersection(imageBounds)
        guard let source = renderRegion(region, shapes: earlierShapes) else { return false }
        let local = target.offsetBy(dx: -region.minX, dy: -region.minY)
        switch shape.tool {
        case .blur: shape.patch = ScreenshotEffects.blur(source, rect: local, radius: radius)
        case .erase: shape.patch = ScreenshotEffects.erase(source, rect: local)
        default: shape.patch = ScreenshotEffects.pixelate(source, block: max(4, 10 * scale))
        }
        shape.patchRect = CGRect(x: imageRect.minX + target.minX / scale,
                                 y: imageRect.minY + target.minY / scale,
                                 width: target.width / scale, height: target.height / scale)
        shape.patchPixels = target
        return shape.patch != nil
    }

    private func renderRegion(_ pr: CGRect, shapes: [Shape]) -> CGImage? {
        guard !pr.isNull, !pr.isEmpty, let crop = image.cropping(to: pr) else { return nil }
        guard !shapes.isEmpty else { return crop }

        let space: CGColorSpace
        if let cs = crop.colorSpace, cs.model == .rgb { space = cs }
        else { space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }
        guard let ctx = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Ось Y вниз — как в окне.
        ctx.translateBy(x: 0, y: CGFloat(crop.height))
        ctx.scaleBy(x: 1, y: -1)
        drawUpright(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height), ctx: ctx)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -pr.minX / scale - imageRect.minX, y: -pr.minY / scale - imageRect.minY)
        ctx.clip(to: sel)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        drawShapes(shapes, ctx: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

// MARK: - Панель инструментов

final class ScreenshotToolbar: NSView {
    weak var overlay: ScreenshotOverlayView?
    private var toolButtons: [(ScreenshotOverlayView.Tool?, NSButton)] = []
    private var colorButton: NSButton!
    private var widthButton: NSButton!
    private let hoverLabel = NSTextField(labelWithString: "")
    private weak var hoveredButton: NSButton?

    init() {
        super.init(frame: .zero)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)

        let tools: [(ScreenshotOverlayView.Tool?, String, String)] = [
            (nil, "cursorarrow", NSLocalizedString("Select (V)", comment: "")),
            (.pen, "pencil", NSLocalizedString("Pen (B)", comment: "")),
            (.line, "line.diagonal", NSLocalizedString("Line (L)", comment: "")),
            (.arrow, "arrow.up.right", NSLocalizedString("Arrow (A)", comment: "")),
            (.rect, "rectangle", NSLocalizedString("Rectangle (R)", comment: "")),
            (.ellipse, "circle", NSLocalizedString("Ellipse (E)", comment: "")),
            (.marker, "highlighter", NSLocalizedString("Marker (M)", comment: "")),
            (.text, "textformat", NSLocalizedString("Text (T)", comment: "")),
            (.pixelate, "checkerboard.rectangle", NSLocalizedString("Pixelate (X)", comment: "")),
            (.blur, "drop", NSLocalizedString("Blur (F)", comment: "")),
            (.eraser, "eraser", NSLocalizedString("Erase annotations (U)", comment: "")),
            (.erase, "rectangle.inset.filled", NSLocalizedString("Erase and blend with background (G)", comment: "")),
        ]
        for (i, (t, sym, tip)) in tools.enumerated() {
            let b = makeButton(sym, tip, #selector(toolClicked(_:)))
            b.tag = i
            toolButtons.append((t, b))
            stack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(separator())
        colorButton = makeButton("circle.fill", NSLocalizedString("Color (click — next)", comment: ""), #selector(colorClicked))
        stack.addArrangedSubview(colorButton)
        widthButton = makeButton("lineweight", NSLocalizedString("Width (click — next)", comment: ""), #selector(widthClicked))
        stack.addArrangedSubview(widthButton)
        stack.addArrangedSubview(separator())
        let actions: [(String, String, Selector)] = [
            ("arrow.uturn.backward", NSLocalizedString("Undo (⌘Z)", comment: ""), #selector(undoClicked)),
            ("text.viewfinder", NSLocalizedString("Recognize text and copy (O)", comment: ""), #selector(ocrClicked)),
            ("pin", NSLocalizedString("Pin on top of windows (P)", comment: ""), #selector(pinClicked)),
            ("square.and.arrow.down", NSLocalizedString("Save to folder (⌘S)", comment: ""), #selector(saveClicked)),
            ("doc.on.doc", NSLocalizedString("Copy (↩ / ⌘C)", comment: ""), #selector(copyClicked)),
            ("xmark", NSLocalizedString("Close (Esc)", comment: ""), #selector(closeClicked)),
        ]
        for (sym, tip, sel) in actions {
            stack.addArrangedSubview(makeButton(sym, tip, sel))
        }

        let size = stack.fittingSize
        let buttons = NSView(frame: CGRect(x: 0, y: 21, width: size.width, height: size.height))
        buttons.wantsLayer = true
        buttons.layer?.cornerRadius = 9
        buttons.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.95).cgColor
        stack.frame = buttons.bounds
        buttons.addSubview(stack)
        addSubview(buttons)
        hoverLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hoverLabel.textColor = .white
        hoverLabel.alignment = .center
        hoverLabel.wantsLayer = true
        hoverLabel.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.95).cgColor
        hoverLabel.layer?.cornerRadius = 5
        hoverLabel.isHidden = true
        addSubview(hoverLabel)
        setFrameSize(CGSize(width: size.width, height: size.height + 21))
    }

    required init?(coder: NSCoder) { fatalError() }

    // Клики мимо кнопок не должны уходить в окно выделения.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    private func makeButton(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage()
        let b = ScreenshotToolButton(image: img, target: self, action: action)
        b.isBordered = false
        b.setAccessibilityLabel(tip)
        b.onHover = { [weak self, weak b] hovered in
            guard let self, let b else { return }
            if hovered {
                self.hoveredButton = b
                self.hoverLabel.stringValue = tip
                let width = min(self.bounds.width, self.hoverLabel.intrinsicContentSize.width + 16)
                self.hoverLabel.frame = CGRect(x: (self.bounds.width - width) / 2, y: 0, width: width, height: 18)
                self.hoverLabel.isHidden = false
            } else if self.hoveredButton === b {
                self.hoveredButton = nil
                self.hoverLabel.isHidden = true
            }
        }
        b.contentTintColor = NSColor(white: 0.92, alpha: 1)
        b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return b
    }

    private func separator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return v
    }

    func refresh() {
        guard let o = overlay else { return }
        for (t, b) in toolButtons {
            let on = t == o.tool
            b.layer?.backgroundColor = on ? NSColor.systemBlue.cgColor : NSColor.clear.cgColor
            b.contentTintColor = on ? .white : NSColor(white: 0.92, alpha: 1)
        }
        colorButton.contentTintColor = o.color
        let weights: [NSFont.Weight] = [.ultraLight, .regular, .heavy]
        widthButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: weights[o.widthIndex])
    }

    @objc private func toolClicked(_ sender: NSButton) { overlay?.setTool(toolButtons[sender.tag].0) }
    @objc private func colorClicked() { overlay?.nextColor() }
    @objc private func widthClicked() { overlay?.nextWidth() }
    @objc private func undoClicked() { overlay?.undo() }
    @objc private func ocrClicked() { overlay?.finish(.ocr) }
    @objc private func pinClicked() { overlay?.finish(.pin) }
    @objc private func saveClicked() { overlay?.finish(.save) }
    @objc private func copyClicked() { overlay?.finish(.copy) }
    @objc private func closeClicked() { overlay?.cancel() }
}

private final class ScreenshotToolButton: NSButton {
    var onHover: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}
