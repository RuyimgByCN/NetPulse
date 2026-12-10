import AppKit
import CoreText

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
    private var rxText: String = "0 B/s"
    private var txText: String = "0 B/s"
    private var rxBps: UInt64 = 0
    private var txBps: UInt64 = 0
    private var paused = false
    private var dimIdle = false
    private var highlightThresholdBps: UInt64 = 0

    private let ctFont: CTFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium) as CTFont
    private let pauseFont: CTFont = NSFont.systemFont(ofSize: 10.5, weight: .medium) as CTFont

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
        highlightThresholdBps: UInt64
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
            highlightThresholdBps != self.highlightThresholdBps

        self.rxBps = rxBps
        self.txBps = txBps
        self.dimIdle = dimIdle
        self.highlightThresholdBps = highlightThresholdBps
        self.rxText = newRx
        self.txText = newTx

        if changed {
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let borderPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 11, yRadius: 11)
        borderPath.lineWidth = 0.5
        NSColor.separatorColor.withAlphaComponent(0.55).setStroke()
        borderPath.stroke()

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.textMatrix = .identity

        let w = bounds.width
        let h = bounds.height
        let leftPad: CGFloat = 9
        let rightPad: CGFloat = 9

        if paused {
            drawCenteredLine(
                "⏸ 已暂停",
                font: pauseFont,
                color: NSColor.secondaryLabelColor.cgColor,
                inWidth: w,
                y: (h - 8.5) * 0.5,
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

        let topBaseline: CGFloat = h - 14.5
        let bottomBaseline: CGFloat = 6.5
        let valueX = leftPad + 11
        let valueW = max(1, w - valueX - rightPad)

        drawLine("↑", font: ctFont, color: txArrowColor, x: leftPad, y: topBaseline, rightAlignedInWidth: nil, ctx: ctx)
        drawLine(txText, font: ctFont, color: txTextColor, x: valueX, y: topBaseline, rightAlignedInWidth: valueW, ctx: ctx)

        drawLine("↓", font: ctFont, color: rxArrowColor, x: leftPad, y: bottomBaseline, rightAlignedInWidth: nil, ctx: ctx)
        drawLine(rxText, font: ctFont, color: rxTextColor, x: valueX, y: bottomBaseline, rightAlignedInWidth: valueW, ctx: ctx)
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
    private static let panelSize = NSSize(width: 104, height: 38)

    private let panel: FloatingSpeedPanel
    private let speedView: FloatingSpeedView

    var onLeftClick: (() -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((NSPoint) -> Void)?

    var anchorView: NSView { speedView }

    init() {
        let initialOrigin = Self.initialOrigin(for: Self.panelSize)
        let frame = NSRect(origin: initialOrigin, size: Self.panelSize)
        let panel = FloatingSpeedPanel(contentRect: frame)
        let speedView = FloatingSpeedView(frame: NSRect(origin: .zero, size: Self.panelSize))

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.panelSize))
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 11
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
        highlightThresholdBps: UInt64
    ) {
        speedView.update(
            rxBps: rxBps,
            txBps: txBps,
            compact: compact,
            useBits: useBits,
            dimIdle: dimIdle,
            highlightThresholdBps: highlightThresholdBps
        )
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
