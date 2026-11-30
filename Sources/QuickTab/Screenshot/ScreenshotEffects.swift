import CoreImage
import Foundation

enum ScreenshotEffects {
    private static let ciContext = CIContext()
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        .union(.byteOrder32Big)

    static func blur(_ image: CGImage, rect: CGRect, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let blurred = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
        let crop = CGRect(x: rect.minX, y: CGFloat(image.height) - rect.maxY,
                          width: rect.width, height: rect.height)
        return ciContext.createCGImage(blurred, from: crop)
    }

    static func pixelate(_ image: CGImage, block: CGFloat) -> CGImage? {
        let width = max(1, Int(CGFloat(image.width) / block))
        let height = max(1, Int(CGFloat(image.height) / block))
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: sRGB, bitmapInfo: bitmapInfo.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Blend the available edge colors across the rectangle. No pixels inside the
    /// rectangle are sampled, so lettering on a flat or gently changing background disappears.
    static func erase(_ image: CGImage, rect: CGRect) -> CGImage? {
        let reduction = min(1, 256 / max(rect.width, rect.height))
        let width = max(2, Int((rect.width * reduction).rounded()))
        let height = max(2, Int((rect.height * reduction).rounded()))
        let left = edge(image, rect: CGRect(x: rect.minX - 1, y: rect.minY, width: 1, height: rect.height),
                        width: 1, height: height)
        let right = edge(image, rect: CGRect(x: rect.maxX, y: rect.minY, width: 1, height: rect.height),
                         width: 1, height: height)
        let top = edge(image, rect: CGRect(x: rect.minX, y: rect.minY - 1, width: rect.width, height: 1),
                       width: width, height: 1)
        let bottom = edge(image, rect: CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: 1),
                          width: width, height: 1)
        guard left != nil || right != nil || top != nil || bottom != nil else { return nil }

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func weight(_ distance: CGFloat) -> CGFloat { 1 / (distance * distance) }

        for y in 0..<height {
            let dy = (CGFloat(y) + 0.5) * rect.height / CGFloat(height)
            let wt = top == nil ? 0 : weight(dy)
            let wb = bottom == nil ? 0 : weight(rect.height - dy)
            for x in 0..<width {
                let dx = (CGFloat(x) + 0.5) * rect.width / CGFloat(width)
                let wl = left == nil ? 0 : weight(dx)
                let wr = right == nil ? 0 : weight(rect.width - dx)
                let total = wl + wr + wt + wb
                let offset = (y * width + x) * 4
                for channel in 0..<3 {
                    let l = CGFloat(left?[y * 4 + channel] ?? 0) * wl
                    let r = CGFloat(right?[y * 4 + channel] ?? 0) * wr
                    let t = CGFloat(top?[x * 4 + channel] ?? 0) * wt
                    let b = CGFloat(bottom?[x * 4 + channel] ?? 0) * wb
                    pixels[offset + channel] = UInt8(clamping: Int(((l + r + t + b) / total).rounded()))
                }
            }
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: sRGB, bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func edge(_ image: CGImage, rect: CGRect, width: Int, height: Int) -> [UInt8]? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard bounds.contains(rect), let strip = image.cropping(to: rect) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: sRGB, bitmapInfo: bitmapInfo.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(strip, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
