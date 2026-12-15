import AppKit

if CommandLine.arguments.last == ShotText.workerFlag {
    do { try ShotText.runWorker() } catch { exit(1) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
