import AppKit

final class SwitcherController {
    private let panel = SwitcherPanel()
    private var windows: [WindowInfo] = []
    private var session: [WindowInfo]?
    private var index = 0
    private var showWork: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var lastPointer: NSPoint?

    /// Задержка перед показом панели: быстрое ⌥Tab просто переключает
    /// на предыдущее окно, не рисуя ничего.
    var showDelay: TimeInterval = 0.12
    var modifier: CGEventFlags = .maskAlternate

    init() {
        panel.search.target = self
        panel.search.action = #selector(searchShots)
        panel.history.onOpen = { [weak self] url in
            self?.end()
            ScreenshotController.shared.openFile(url)
        }
        panel.onClose = { [weak self] i in self?.closeWindow(at: i) }
        panel.onClick = { [weak self] i in
            self?.index = i
            self?.commit()
        }
        Previews.shared.onUpdate = { [weak self] id, img in self?.panel.setPreview(id, img) }
    }

    @objc private func searchShots() {
        end()
        HistorySearch.shared.show()
    }

    private var warmedUp = false

    func update(_ list: [WindowInfo]) {
        windows = list
        Previews.shared.prune(keeping: Set(list.map(\.id)))
        if !warmedUp && !list.isEmpty {
            warmedUp = true
            warmUpPreviews()
        }
    }

    /// Сделать снимки заранее, чтобы при первом ⌥Tab превью уже были.
    func warmUpPreviews() {
        Previews.shared.refresh(Array(windows.prefix(30)))
    }

    func handle(_ action: HotkeyTap.Action) {
        switch action {
        case .begin(let reverse): begin(reverse: reverse)
        case .next: session == nil ? begin(reverse: false) : step(1)
        case .previous: session == nil ? begin(reverse: true) : step(-1)
        case .commit:
            updateHover()
            commit()
        case .close:
            updateHover()
            closeWindow(at: index)
        case .cancel: end()
        }
    }

    private func begin(reverse: Bool) {
        guard !windows.isEmpty else { return }
        let list = windows
        session = list
        // Если активное приложение без окон (например, Finder на рабочем столе),
        // то «предыдущее» окно — это первое в списке.
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let start = (list[0].pid == frontPID && !list[0].isMinimized) ? 1 : 0
        index = reverse ? list.count - 1 : min(start, list.count - 1)
        // Снимки обновляются в фоне; панель покажет кэш и подменит картинки по мере готовности.
        Previews.shared.refresh(Array(list.prefix(30)))

        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.show() }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + showDelay, execute: work)
    }

    private func show() {
        guard let s = session else { return }
        // Страховка от «залипания»: если модификатор уже отпущен, а событие потерялось.
        if !CGEventSource.flagsState(.combinedSessionState).contains(modifier) {
            commit()
            return
        }
        panel.present(s, selected: index, previews: Previews.shared.enabled && Previews.shared.hasPermission)
        // Finder owns mouse events during a drag. Sample only while the panel is open.
        lastPointer = NSEvent.pressedMouseButtons & 1 == 0 ? NSEvent.mouseLocation : nil
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            self?.updateHover()
        }
        hoverTimer?.invalidate()
        hoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        updateHover()
    }

    private func updateHover() {
        guard hoverTimer != nil, panel.isVisible else { return }
        let point = NSEvent.mouseLocation
        guard point != lastPointer else { return }
        lastPointer = point
        guard let hovered = panel.itemIndex(at: point), hovered != index else { return }
        index = hovered
        panel.select(index)
    }

    private func step(_ d: Int) {
        guard let s = session, !s.isEmpty else { return }
        lastPointer = NSEvent.mouseLocation
        index = (index + d + s.count) % s.count
        if panel.isVisible { panel.select(index) }
    }

    private func closeWindow(at position: Int) {
        guard panel.isVisible, let session, session.indices.contains(position) else { return }
        let target = session[position]
        end()
        DispatchQueue.global(qos: .userInitiated).async {
            guard let button = AX.element(target.element, kAXCloseButtonAttribute),
                  AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                DispatchQueue.main.async { Toast.show(NSLocalizedString("Can't close this window", comment: "")) }
                return
            }
        }
    }

    private func commit() {
        guard let s = session, s.indices.contains(index) else { end(); return }
        let w = s[index]
        end()
        // Оптимистично обновляем порядок, не дожидаясь, пока приложение отреагирует.
        if let i = windows.firstIndex(where: { $0.id == w.id }) {
            windows.insert(windows.remove(at: i), at: 0)
        }
        WindowTracker.shared.markFocused(w.id)
        Activator.activate(w)
    }

    private func end() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        session = nil
        showWork?.cancel()
        showWork = nil
        panel.orderOut(nil)
    }
}
