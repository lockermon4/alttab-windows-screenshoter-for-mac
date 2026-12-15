import AppKit

enum Clipboard {
    @discardableResult
    static func copy(_ text: String, ifUnchangedSince revision: Int? = nil,
                     to board: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        return write(item, to: board, revision: revision)
    }

    @discardableResult
    static func copy(_ image: CGImage, scale: CGFloat, to board: NSPasteboard = .general) -> Bool {
        let revision = board.changeCount
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let item = NSPasteboardItem()
        if let png = rep.representation(using: .png, properties: [:]) { item.setData(png, forType: .png) }
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        return write(item, to: board, revision: revision)
    }

    private static func write(_ item: NSPasteboardItem, to board: NSPasteboard, revision: Int?) -> Bool {
        if let revision, board.changeCount != revision {
            Toast.show(NSLocalizedString("Clipboard changed. Kept the newer copy.", comment: ""))
            return false
        }
        if !item.types.isEmpty {
            board.clearContents()
            if board.writeObjects([item]) { return true }
        }
        Toast.show(NSLocalizedString("Couldn't copy to clipboard", comment: ""))
        return false
    }
}
