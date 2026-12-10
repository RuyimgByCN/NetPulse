import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = LiteAppDelegate()
    app.delegate = delegate
    app.run()
}
