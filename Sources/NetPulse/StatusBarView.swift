import AppKit
import CoreText

@MainActor
final class StatusBarView: NSView {
    private var rxText: String = "0 B/s"
    private var txText: String = "0 B/s"
    private var rxBps: UInt64 = 0
    private var txBps: UInt64 = 0
    private var paused = false
    private var dimIdle = false
    private var highlightThresholdBps: UInt64 = 0
    private var showArrows = false

    private let ctFont: CTFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium) as CTFont
    private let pauseFont: CTFont = NSFont.systemFont(ofSize: 10, weight: .medium) as CTFont

    var onLeftClick: (() -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.textMatrix = .identity

        let w = bounds.width
        let h = bounds.height
        let leftPad: CGFloat = 4
        let rightPad: CGFloat = 4

        if paused {
            drawLine(
                "⏸ 已暂停",
                font: pauseFont,
                color: NSColor.secondaryLabelColor.cgColor,
                x: leftPad,
                y: (h - 7.5) * 0.5,
                rightAlignedInWidth: w - leftPad - rightPad,
                ctx: ctx
            )
            return
        }

        let isIdle = dimIdle && rxBps < 1024 && txBps < 1024
        let baseTextColor = isIdle ? NSColor.tertiaryLabelColor.cgColor : NSColor.labelColor.cgColor
        let baseArrowColor = isIdle ? NSColor.tertiaryLabelColor.cgColor : NSColor.secondaryLabelColor.cgColor

        let txHigh = highlightThresholdBps > 0 && txBps >= highlightThresholdBps
        let rxHigh = highlightThresholdBps > 0 && rxBps >= highlightThresholdBps

        let txTextColor = txHigh ? NetPulseColors.uploadPink.cgColor : baseTextColor
        let txArrowColor = txHigh ? NetPulseColors.uploadPink.cgColor : baseArrowColor
        let rxTextColor = rxHigh ? NetPulseColors.downloadGreen.cgColor : baseTextColor
        let rxArrowColor = rxHigh ? NetPulseColors.downloadGreen.cgColor : baseArrowColor

        let topBaseline: CGFloat = h - 9.0
        let bottomBaseline: CGFloat = 3.0
        let valueX = showArrows ? (leftPad + 9) : leftPad
        let valueW = max(1, w - valueX - rightPad)

        if showArrows {
            drawLine("↑", font: ctFont, color: txArrowColor, x: leftPad, y: topBaseline, rightAlignedInWidth: nil, ctx: ctx)
        }
        drawLine(txText, font: ctFont, color: txTextColor, x: valueX, y: topBaseline, rightAlignedInWidth: valueW, ctx: ctx)

        if showArrows {
            drawLine("↓", font: ctFont, color: rxArrowColor, x: leftPad, y: bottomBaseline, rightAlignedInWidth: nil, ctx: ctx)
        }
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

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            showContextMenu(with: event)
            return
        }
        onLeftClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(with: event)
    }

    private func showContextMenu(with event: NSEvent) {
        guard let menu = onBuildContextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
