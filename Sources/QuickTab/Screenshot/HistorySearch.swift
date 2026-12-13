import AppKit

final class HistorySearch: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let shared = HistorySearch()
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 456),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let field = NSSearchField(frame: CGRect(x: 16, y: 411, width: 548, height: 28))
    private let status = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private var shots: [(URL, CGImage)] = []
    private var matches: [Int] = []
    private var cache: [URL: String] = [:]
    private var generation = 0

    private override init() {
        super.init()
        window.title = NSLocalizedString("Search screenshots", comment: "")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        field.placeholderString = NSLocalizedString("Search text in recent screenshots", comment: "")
        field.delegate = self
        field.target = self
        field.action = #selector(submit)
        field.sendsSearchStringImmediately = false
        window.contentView?.addSubview(field)
        let scroll = NSScrollView(frame: CGRect(x: 16, y: 36, width: 548, height: 364))
        scroll.hasVerticalScroller = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shot"))
        column.width = 524
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 70
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected)
        scroll.documentView = table
        window.contentView?.addSubview(scroll)
        status.frame = CGRect(x: 18, y: 8, width: 544, height: 20)
        status.textColor = .secondaryLabelColor
        window.contentView?.addSubview(status)
    }

    func show() {
        guard ShotHistory.shared.enabled else { return }
        generation += 1
        let token = generation
        field.stringValue = ""
        shots = []
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        ShotHistory.shared.thumbnails { [weak self] images in
            guard let self, self.generation == token else { return }
            self.shots = images
            let current = Set(images.map { $0.0 })
            self.cache = self.cache.filter { current.contains($0.key) }
            self.refresh()
            self.indexNext(token)
        }
    }

    private func indexNext(_ token: Int) {
        guard let url = shots.first(where: { cache[$0.0] == nil })?.0 else { return }
        DispatchQueue.global(qos: .utility).async {
            let text = autoreleasepool { () -> String in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
                      let lines = try? ShotText.lines(in: image) else { return "" }
                return lines.map(\.text).joined(separator: " ")
            }
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.cache[url] = text
                self.refresh()
                self.indexNext(token)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        generation += 1
        shots = []
        matches = []
        table.reloadData()
    }

    func clear() {
        window.close()
        cache.removeAll()
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    private func refresh() {
        let query = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = matches.indices.contains(table.selectedRow) ? matches[table.selectedRow] : nil
        matches = shots.indices.filter { query.isEmpty || cache[shots[$0].0]?.localizedStandardContains(query) == true }
        table.reloadData()
        if let selected, let row = matches.firstIndex(of: selected) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let count = shots.filter { cache[$0.0] != nil }.count
        if count < shots.count {
            status.stringValue = String(format: NSLocalizedString("Reading text… %ld/%ld", comment: ""), count, shots.count)
        } else if matches.isEmpty {
            status.stringValue = NSLocalizedString("No matching screenshots", comment: "")
        } else {
            status.stringValue = NSLocalizedString("Double-click to edit · Return opens the first match", comment: "")
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let (url, image) = shots[matches[row]]
        let cell = NSView(frame: CGRect(x: 0, y: 0, width: 520, height: 70))
        let thumbnail = NSImageView(frame: CGRect(x: 4, y: 4, width: 100, height: 62))
        thumbnail.image = NSImage(cgImage: image, size: .zero)
        cell.addSubview(thumbnail)
        let snippet = NSTextField(wrappingLabelWithString: "")
        snippet.frame = CGRect(x: 118, y: 8, width: 394, height: 52)
        snippet.maximumNumberOfLines = 3
        let text = cache[url] ?? ""
        let query = field.stringValue
        if !query.isEmpty, let range = text.localizedStandardRange(of: query) {
            let start = text.index(range.lowerBound, offsetBy: -32, limitedBy: text.startIndex) ?? text.startIndex
            snippet.stringValue = String(text[start...].prefix(180))
        } else {
            snippet.stringValue = text.isEmpty ? (cache[url] == nil ? "…" : NSLocalizedString("No text found", comment: "")) : String(text.prefix(180))
        }
        cell.addSubview(snippet)
        return cell
    }

    @objc private func submit() {
        guard NSApp.currentEvent?.type == .keyDown, [36, 76].contains(NSApp.currentEvent?.keyCode ?? 0) else { return }
        open(row: 0)
    }

    @objc private func openSelected() { open(row: table.clickedRow) }

    private func open(row: Int) {
        guard matches.indices.contains(row) else { return }
        let url = shots[matches[row]].0
        window.close()
        ScreenshotController.shared.openFile(url)
    }
}
