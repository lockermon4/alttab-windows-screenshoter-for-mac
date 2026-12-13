import AppKit
import ImageIO

final class ShotHistory {
    static let shared = ShotHistory()
    private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("QuickTab/History", isDirectory: true)
    private let queue = DispatchQueue(label: "QuickTab.history", qos: .utility)
    private let key = "saveShotHistory"
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            if !newValue { clear() }
        }
    }

    private func files() -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return (contents ?? []).filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func add(_ image: CGImage, scale: CGFloat) {
        guard enabled else { return }
        let name = "\(Date().timeIntervalSince1970)-\(UUID().uuidString).png"
        queue.async {
            do {
                try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                guard let data = ScreenshotController.pngData(image, scale: scale) else { return }
                try data.write(to: self.directory.appendingPathComponent(name), options: .atomic)
                for file in self.files().dropFirst(20) { try FileManager.default.removeItem(at: file) }
            } catch { NSLog("QuickTab history: %@", error.localizedDescription) }
        }
    }

    func clear() {
        HistorySearch.shared.clear()
        queue.async {
            do {
                for file in self.files() { try FileManager.default.removeItem(at: file) }
            } catch {
                DispatchQueue.main.async { Toast.show(NSLocalizedString("Couldn't clear history", comment: "")) }
            }
        }
    }

    func thumbnails(_ completion: @escaping ([(URL, CGImage)]) -> Void) {
        queue.async {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 168]
            let results = self.files().prefix(20).compactMap { url -> (URL, CGImage)? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return (url, image)
            }
            DispatchQueue.main.async { completion(results) }
        }
    }
}

final class HistoryStrip: NSScrollView {
    var onOpen: ((URL) -> Void)?
    private var urls: [URL] = []
    private let row = NSView()
    private var generation = 0

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        documentView = row
    }

    required init?(coder: NSCoder) { fatalError() }

    func load() {
        generation += 1
        let request = generation
        row.subviews.forEach { $0.removeFromSuperview() }
        urls.removeAll()
        ShotHistory.shared.thumbnails { [weak self] shots in
            guard let self, self.generation == request, ShotHistory.shared.enabled else { return }
            self.row.frame = CGRect(x: 0, y: 0, width: max(self.bounds.width, CGFloat(shots.count) * 92), height: 66)
            self.contentView.scroll(to: .zero)
            if shots.isEmpty {
                let label = NSTextField(labelWithString: NSLocalizedString("No recent screenshots", comment: ""))
                label.sizeToFit()
                label.setFrameOrigin(NSPoint(x: 4, y: 25))
                self.row.addSubview(label)
            }
            for (i, shot) in shots.enumerated() {
                self.urls.append(shot.0)
                let button = NSButton(image: NSImage(cgImage: shot.1, size: .zero), target: self, action: #selector(self.openShot(_:)))
                button.frame = CGRect(x: CGFloat(i) * 92, y: 6, width: 84, height: 56)
                button.tag = i
                button.isBordered = false
                button.imageScaling = .scaleProportionallyUpOrDown
                button.toolTip = NSLocalizedString("Click to edit screenshot", comment: "")
                self.row.addSubview(button)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { super.scrollWheel(with: event); return }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 24)
        row.scroll(NSPoint(x: contentView.bounds.minX - delta, y: 0))
    }

    @objc private func openShot(_ sender: NSButton) {
        if urls.indices.contains(sender.tag) { onOpen?(urls[sender.tag]) }
    }
}
