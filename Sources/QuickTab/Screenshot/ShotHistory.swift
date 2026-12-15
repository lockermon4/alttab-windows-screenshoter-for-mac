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
