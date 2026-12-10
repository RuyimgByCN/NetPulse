import AppKit

#if DEBUG
if let idx = CommandLine.arguments.firstIndex(of: "--render-preview"),
   idx + 1 < CommandLine.arguments.count {
    let outputDir = CommandLine.arguments[idx + 1]
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        do {
            try PreviewRenderer.renderAll(to: outputDir)
        } catch {
            fputs("Preview render failed: \(error)\n", stderr)
            exit(1)
        }
    }
    exit(0)
}
#endif

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
