import AppKit
import Vision

enum ImageTools {
    static func scanQR(_ image: CGImage, in window: NSWindow) {
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                let values = request.results?.compactMap(\.payloadStringValue) ?? []
                DispatchQueue.main.async { [weak window] in
                    guard let window, window.isVisible else { return }
                    guard !values.isEmpty else {
                        Toast.show(NSLocalizedString("No QR code found", comment: ""))
                        return
                    }
                    let result = values.joined(separator: "\n")
                    let alert = NSAlert()
                    alert.messageText = NSLocalizedString("QR code", comment: "")
                    alert.informativeText = String(result.prefix(600))
                    alert.addButton(withTitle: NSLocalizedString("Copy", comment: ""))
                    alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
                    alert.beginSheetModal(for: window) { answer in
                        guard answer == .alertFirstButtonReturn else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result, forType: .string)
                    }
                }
            } catch {
                DispatchQueue.main.async { Toast.show(NSLocalizedString("QR scan failed", comment: "")) }
            }
        }
    }

    static func framed(_ image: CGImage, style: Int) -> CGImage? {
        let pad = max(16, min(160, min(image.width, image.height) / 10))
        let width = image.width + pad * 2
        let height = image.height + pad * 2
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let colors: [CGColor]
        switch style {
        case 0: colors = [CGColor(srgbRed: 0.21, green: 0.32, blue: 0.83, alpha: 1),
                          CGColor(srgbRed: 0.83, green: 0.56, blue: 1, alpha: 1)]
        case 1: colors = [CGColor(gray: 0.16, alpha: 1), CGColor(gray: 0.06, alpha: 1)]
        default: colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 0.88, alpha: 1)]
        }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return nil }
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        let rect = CGRect(x: pad, y: pad, width: image.width, height: image.height)
        let radius = CGFloat(pad) * 0.35
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -radius / 2), blur: CGFloat(pad) * 0.55,
                      color: CGColor(gray: 0, alpha: 0.38))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }
}
