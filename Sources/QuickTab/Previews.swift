import AppKit
import ScreenCaptureKit

/// Миниатюры окон. Включаются галочкой в меню и требуют разрешения
/// «Запись экрана» — без него macOS не отдаёт картинку чужих окон.
/// Снимки делаются в фоне и кэшируются: панель никогда их не ждёт.
final class Previews {
    static let shared = Previews()

    /// Вызывается на главном потоке, когда пришёл свежий снимок.
    var onUpdate: ((CGWindowID, NSImage) -> Void)?

    /// Максимальная сторона миниатюры в точках.
    static let maxSide: CGFloat = 210

    private let key = "showPreviews"
    private var cache: [CGWindowID: NSImage] = [:]
    private var liveTask: Task<Void, Never>?
    private var capturedAt: [CGWindowID: Date] = [:]

    var isSupported: Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    var enabled: Bool {
        isSupported && UserDefaults.standard.bool(forKey: key)
    }

    var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Запросить «Запись экрана». Заодно делает пробный запрос к ScreenCaptureKit —
    /// именно он гарантированно добавляет QuickTab в список в Настройках
    /// (одного CGRequestScreenCaptureAccess после сброса разрешений бывает мало).
    func requestPermission() {
        guard !hasPermission else { return }
        CGRequestScreenCaptureAccess()
        if #available(macOS 14.0, *) {
            Task.detached {
                _ = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            }
        }
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: key)
        if on {
            requestPermission()
        } else {
            stop()
            cache.removeAll()
            capturedAt.removeAll()
        }
    }

    func image(for id: CGWindowID) -> NSImage? { cache[id] }

    // One batch at a time. Never start a capture for an invisible panel.
    func start(_ windows: [WindowInfo], selected: @escaping () -> CGWindowID?) {
        stop()
        guard #available(macOS 14, *), enabled, hasPermission else { return }
        let ids = windows.filter { !$0.isMinimized && !$0.isAppHidden }.map(\.id)
        guard !ids.isEmpty else { return }
        liveTask = Task { @MainActor [weak self] in
            var pending = ids
            var cursor = 0
            var lastLive = Date.distantPast
            while !Task.isCancelled, let self {
                let focus = selected()
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                let live = Appearance.live && !lowPower
                var batch = [CGWindowID]()
                if let focus, ids.contains(focus), (live && Date().timeIntervalSince(lastLive) >= 0.25) || pending.contains(focus) {
                    lastLive = Date()
                    batch.append(focus)
                    pending.removeAll { $0 == focus }
                }
                while !pending.isEmpty && batch.count < 3 { batch.append(pending.removeFirst()) }
                if live && pending.isEmpty && ids.count > 1 && batch.count < 2 {
                    let other = ids[cursor % ids.count]
                    cursor += 1
                    if other != focus { batch.append(other) }
                }
                let now = Date()
                batch.removeAll { id in
                    now.timeIntervalSince(self.capturedAt[id] ?? .distantPast) < (live && id == focus ? 0.20 : 0.85)
                }
                if !batch.isEmpty {
                    let images = await Capturer.shared.capture(batch, maxSide: Previews.maxSide)
                    guard !Task.isCancelled else { return }
                    for (id, image) in images { self.store(id, image) }
                }
                if pending.isEmpty && !live { break }
                try? await Task.sleep(nanoseconds: pending.isEmpty ? 250_000_000 : 60_000_000)
            }
        }
    }

    func stop() {
        liveTask?.cancel()
        liveTask = nil
    }

    /// Убрать снимки закрытых окон.
    func prune(keeping ids: Set<CGWindowID>) {
        for id in cache.keys where !ids.contains(id) {
            cache[id] = nil
            capturedAt[id] = nil
        }
    }

    private func store(_ id: CGWindowID, _ cg: CGImage) {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let img = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
        if cache.count >= 48, cache[id] == nil,
           let oldest = capturedAt.min(by: { $0.value < $1.value })?.key {
            cache[oldest] = nil
            capturedAt[oldest] = nil
        }
        cache[id] = img
        capturedAt[id] = Date()
        onUpdate?(id, img)
    }
}

@available(macOS 14.0, *)
private actor Capturer {
    static let shared = Capturer()

    private var windows: [CGWindowID: SCWindow] = [:]
    private var fetchedAt = Date.distantPast

    func capture(_ ids: [CGWindowID], maxSide: CGFloat) async -> [(CGWindowID, CGImage)] {
        // Список окон ScreenCaptureKit дорогой — обновляем не чаще раза в 0.3–1.5 с.
        let age = Date().timeIntervalSince(fetchedAt)
        let missing = ids.contains { windows[$0] == nil }
        if age > 1.5 || (missing && age > 0.3) {
            if let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) {
                windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
                fetchedAt = Date()
            }
        }

        let targets = ids.compactMap { windows[$0] }
        return await withTaskGroup(of: (CGWindowID, CGImage)?.self) { group in
            for w in targets {
                group.addTask {
                    let frame = w.frame
                    guard !Task.isCancelled, frame.width > 1, frame.height > 1 else { return nil }
                    let scale = min(1, maxSide / max(frame.width, frame.height)) * 2 // ×2 для Retina
                    let cfg = SCStreamConfiguration()
                    cfg.width = max(1, Int(frame.width * scale))
                    cfg.height = max(1, Int(frame.height * scale))
                    cfg.showsCursor = false
                    cfg.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: w)
                    if let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) {
                        return (w.windowID, img)
                    }
                    return nil
                }
            }
            var results = [(CGWindowID, CGImage)]()
            for await result in group { if let result { results.append(result) } }
            return results
        }
    }
}
