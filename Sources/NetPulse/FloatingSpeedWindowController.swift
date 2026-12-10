import AppKit
import CoreText
import NetPulseShared

private final class FloatingSpeedPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingSpeedView: NSView {
    private static let horizontalPad: CGFloat = 5.0
    private static let arrowSpacing: CGFloat = 1.5
    private static let minPausedContentWidth: CGFloat = 38.0
    private static let speedFont: CTFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium) as CTFont
    private static var cachedPausedFont: CTFont?
    private static var pausedFont: CTFont {
        if let f = cachedPausedFont { return f }
        let f = NSFont.systemFont(ofSize: 9.5, weight: .medium) as CTFont
        cachedPausedFont = f
        return f
    }
    private static var cachedArrowColumnWidth: CGFloat?
    private static var arrowColumnWidth: CGFloat {
        if let w = cachedArrowColumnWidth { return w }
        let w = ceil(max(measureWidth("↑", font: speedFont), measureWidth("↓", font: speedFont)) + arrowSpacing)
        cachedArrowColumnWidth = w
        return w
    }

    private var rxText: String = "0 B/s"
    private var txText: String = "0 B/s"
    private var rxBps: UInt64 = 0
    private var txBps: UInt64 = 0
    private var paused = false
    private var dimIdle = false
    private var highlightThresholdBps: UInt64 = 0
    private var showArrows = false

    private var dragStartMouseScreen: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var didDrag = false

    var onLeftClick: (() -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    static func preferredWidth(compact: Bool, useBits: Bool, showArrows: Bool) -> CGFloat {
        let samples: [String]
        switch (useBits, compact) {
        case (true, true):
            samples = ["999 b", "99.9 Kb", "9.99 Mb", "9.99 Gb"]
        case (true, false):
            samples = ["999 bps", "99.9 Kbps", "9.99 Mbps", "9.99 Gbps"]
        case (false, true):
            samples = ["999 B/s", "99.9 K/s", "9.99 M/s", "9.99 G/s"]
        case (false, false):
            samples = ["999 B/s", "99.9 KB/s", "9.99 MB/s", "9.99 GB/s"]
        }

        let maxSpeedWidth = samples.map { measureWidth($0, font: speedFont) }.max() ?? 0
        let arrowWidth = showArrows ? arrowColumnWidth : 0
        let contentWidth = max(maxSpeedWidth + arrowWidth, minPausedContentWidth)
        return ceil(contentWidth + horizontalPad * 2)
    }

    private static func measureWidth(_ text: String, font: CTFont) -> CGFloat {
        let attrs: [CFString: Any] = [kCTFontAttributeName: font]
        let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    func setPaused(_ isPaused: Bool) {
        if paused == isPaused {
            return
        }
        paused = isPaused
        needsDisplay = true
    }

    func update(
        rxBps: UInt64,
        txBps: UInt64,
        compact: Bool,
        useBits: Bool,
        dimIdle: Bool,
        highlightThresholdBps: UInt64,
        showArrows: Bool
    ) {
        let newRx = Formatters.formatSpeed(rxBps, compact: compact, useBits: useBits)
        let newTx = Formatters.formatSpeed(txBps, compact: compact, useBits: useBits)
        let newTxHigh = highlightThresholdBps > 0 && txBps >= highlightThresholdBps
        let oldTxHigh = self.highlightThresholdBps > 0 && self.txBps >= self.highlightThresholdBps
        let newRxHigh = highlightThresholdBps > 0 && rxBps >= highlightThresholdBps
        let oldRxHigh = self.highlightThresholdBps > 0 && self.rxBps >= self.highlightThresholdBps
        let newIdle = dimIdle && rxBps < 1024 && txBps < 1024
        let oldIdle = self.dimIdle && self.rxBps < 1024 && self.txBps < 1024

        let changed = newRx != rxText ||
            newTx != txText ||
            newTxHigh != oldTxHigh ||
            newRxHigh != oldRxHigh ||
            newIdle != oldIdle ||
            dimIdle != self.dimIdle ||
            highlightThresholdBps != self.highlightThresholdBps ||
            showArrows != self.showArrows

        self.rxBps = rxBps
        self.txBps = txBps
        self.dimIdle = dimIdle
        self.highlightThresholdBps = highlightThresholdBps
        self.showArrows = showArrows
        self.rxText = newRx
        self.txText = newTx

        if changed {
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let borderPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        borderPath.lineWidth = 0.5
        NSColor.separatorColor.withAlphaComponent(0.55).setStroke()
        borderPath.stroke()

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.textMatrix = .identity

        let w = bounds.width
        let h = bounds.height
        let leftPad = Self.horizontalPad
        let rightPad = Self.horizontalPad

        if paused {
            drawCenteredLine(
                L10n.tr("⏸ 已暂停", "Paused"),
                font: Self.pausedFont,
                color: NSColor.secondaryLabelColor.cgColor,
                inWidth: w,
                y: (h - 7.5) * 0.5,
                ctx: ctx
            )
            return
        }

        let isIdle = dimIdle && rxBps < 1024 && txBps < 1024
        let baseTextColor = isIdle ? NSColor.tertiaryLabelColor.cgColor : NSColor.labelColor.cgColor
        let txArrowColor = isIdle ? NSColor.tertiaryLabelColor.cgColor : NetPulseColors.uploadPink.cgColor
        let rxArrowColor = isIdle ? NSColor.tertiaryLabelColor.cgColor : NetPulseColors.downloadGreen.cgColor

        let txHigh = highlightThresholdBps > 0 && txBps >= highlightThresholdBps
        let rxHigh = highlightThresholdBps > 0 && rxBps >= highlightThresholdBps

        let txTextColor = txHigh ? NetPulseColors.uploadPink.cgColor : baseTextColor
        let rxTextColor = rxHigh ? NetPulseColors.downloadGreen.cgColor : baseTextColor

        let topBaseline: CGFloat = h - 11.5
        let bottomBaseline: CGFloat = 4.5
        let valueX = showArrows ? (leftPad + Self.arrowColumnWidth) : leftPad
        let valueW = max(1, w - valueX - rightPad)

        if showArrows {
            drawLine("↑", font: Self.speedFont, color: txArrowColor, x: leftPad, y: topBaseline, rightAlignedInWidth: nil, ctx: ctx)
        }
        drawLine(txText, font: Self.speedFont, color: txTextColor, x: valueX, y: topBaseline, rightAlignedInWidth: valueW, ctx: ctx)

        if showArrows {
            drawLine("↓", font: Self.speedFont, color: rxArrowColor, x: leftPad, y: bottomBaseline, rightAlignedInWidth: nil, ctx: ctx)
        }
        drawLine(rxText, font: Self.speedFont, color: rxTextColor, x: valueX, y: bottomBaseline, rightAlignedInWidth: valueW, ctx: ctx)
    }

    private func drawLine(
        _ text: String,
        font: CTFont,
        color: CGColor,
        x: CGFloat,
        y: CGFloat,
        rightAlignedInWidth width: CGFloat?,
        ctx: CGContext
    ) {
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)

        var drawX = x
        if let width {
            let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
            drawX = x + max(0, width - CGFloat(lineWidth))
        }
        ctx.textPosition = CGPoint(x: drawX, y: y)
        CTLineDraw(line, ctx)
    }

    private func drawCenteredLine(
        _ text: String,
        font: CTFont,
        color: CGColor,
        inWidth width: CGFloat,
        y: CGFloat,
        ctx: CGContext
    ) {
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let drawX = max(0, (width - lineWidth) * 0.5)
        ctx.textPosition = CGPoint(x: drawX, y: y)
        CTLineDraw(line, ctx)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            showContextMenu(with: event)
            return
        }
        dragStartMouseScreen = NSEvent.mouseLocation
        dragStartWindowOrigin = window?.frame.origin ?? .zero
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseScreen.x
        let dy = current.y - dragStartMouseScreen.y
        if !didDrag {
            guard hypot(dx, dy) >= 4.0 else { return }
            didDrag = true
            onDragBegan?()
        }
        window.setFrameOrigin(NSPoint(x: dragStartWindowOrigin.x + dx, y: dragStartWindowOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if didDrag {
            let origin = window?.frame.origin ?? dragStartWindowOrigin
            didDrag = false
            onDragEnded?(origin)
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(with: event)
    }

    private func showContextMenu(with event: NSEvent) {
        guard let menu = onBuildContextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

@MainActor
final class FloatingSpeedWindowController: NSWindowController {
    private static let panelHeight: CGFloat = 30

    private let panel: FloatingSpeedPanel
    private let speedView: FloatingSpeedView

    var onLeftClick: (() -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?

    var anchorView: NSView { speedView }

    init() {
        let initialWidth = FloatingSpeedView.preferredWidth(
            compact: NetCoreBridge.shared.compactStatusUnits,
            useBits: NetCoreBridge.shared.useBitsPerSecond,
            showArrows: NetCoreBridge.shared.showFloatingArrows
        )
        let initialSize = NSSize(width: initialWidth, height: Self.panelHeight)
        let initialOrigin = Self.initialOrigin(for: initialSize)
        let frame = NSRect(origin: initialOrigin, size: initialSize)
        let panel = FloatingSpeedPanel(contentRect: frame)
        let speedView = FloatingSpeedView(frame: NSRect(origin: .zero, size: initialSize))

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialSize))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 8
        effectView.layer?.masksToBounds = true

        speedView.autoresizingMask = [.width, .height]
        effectView.addSubview(speedView)
        panel.contentView = effectView

        self.panel = panel
        self.speedView = speedView
        super.init(window: panel)

        speedView.onLeftClick = { [weak self] in
            self?.onLeftClick?()
        }
        speedView.onBuildContextMenu = { [weak self] in
            self?.onBuildContextMenu?() ?? NSMenu()
        }
        speedView.onDragBegan = { [weak self] in
            self?.onDragBegan?()
        }
        speedView.onDragEnded = { [weak self] origin in
            NetCoreBridge.shared.floatingWindowOrigin = origin
            self?.onDragEnded?(origin)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showFloating() {
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func setPaused(_ isPaused: Bool) {
        speedView.setPaused(isPaused)
    }

    func update(
        rxBps: UInt64,
        txBps: UInt64,
        compact: Bool,
        useBits: Bool,
        dimIdle: Bool,
        highlightThresholdBps: UInt64,
        showArrows: Bool
    ) {
        resizeIfNeeded(
            forWidth: FloatingSpeedView.preferredWidth(
                compact: compact,
                useBits: useBits,
                showArrows: showArrows
            )
        )
        speedView.update(
            rxBps: rxBps,
            txBps: txBps,
            compact: compact,
            useBits: useBits,
            dimIdle: dimIdle,
            highlightThresholdBps: highlightThresholdBps,
            showArrows: showArrows
        )
    }

    private func resizeIfNeeded(forWidth targetWidth: CGFloat) {
        let oldFrame = panel.frame
        guard abs(oldFrame.width - targetWidth) > 0.5 else { return }
        let screenFrame = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let newX = oldFrame.midX >= screenFrame.midX
            ? (oldFrame.maxX - targetWidth)
            : oldFrame.origin.x
        let newFrame = NSRect(x: newX, y: oldFrame.origin.y, width: targetWidth, height: oldFrame.height)
        panel.setFrame(newFrame, display: true)
        panel.invalidateShadow()
        speedView.needsDisplay = true
        if NetCoreBridge.shared.floatingWindowOrigin != nil {
            NetCoreBridge.shared.floatingWindowOrigin = newFrame.origin
        }
    }

    func preferredPopoverEdge() -> NSRectEdge {
        let screenFrame = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return panel.frame.midY < screenFrame.midY ? .maxY : .minY
    }

    private static func initialOrigin(for size: NSSize) -> NSPoint {
        if let saved = NetCoreBridge.shared.floatingWindowOrigin {
            let savedRect = NSRect(origin: saved, size: size)
            let isVisible = NSScreen.screens.contains { screen in
                let inter = screen.visibleFrame.intersection(savedRect)
                return !inter.isNull && inter.width >= 24 && inter.height >= 24
            }
            if isVisible {
                return saved
            }
        }

        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visible.maxX - size.width - 24,
            y: visible.maxY - size.height - 24
        )
    }
}
