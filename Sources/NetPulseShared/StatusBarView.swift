import AppKit
import CoreText

@MainActor
public final class StatusBarView: NSView {
    private static let horizontalPad: CGFloat = 1.0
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

    public var onLeftClick: (() -> Void)?
    public var onBuildContextMenu: (() -> NSMenu)?
    public var openContextMenuOnLeftClick = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public static func preferredWidth(compact: Bool, useBits: Bool, showArrows: Bool) -> CGFloat {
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

    public func setPaused(_ isPaused: Bool) {
        if paused == isPaused {
            return
        }
        paused = isPaused
        needsDisplay = true
    }

    public func update(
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

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.textMatrix = .identity

        let w = bounds.width
        let h = bounds.height
        let leftPad = Self.horizontalPad
        let rightPad = Self.horizontalPad

        if paused {
            let pauseText = L10n.tr("⏸ 已暂停", "Paused")
            let pauseW = Self.measureWidth(pauseText, font: Self.pausedFont)
            let drawX = max(leftPad, (w - pauseW) * 0.5)
            drawLine(
                pauseText,
                font: Self.pausedFont,
                color: NSColor.secondaryLabelColor.cgColor,
                x: drawX,
                y: (h - 7.5) * 0.5,
                rightAlignedInWidth: nil,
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

    public override func mouseDown(with event: NSEvent) {
        if openContextMenuOnLeftClick || event.modifierFlags.contains(.control) {
            showContextMenu(with: event)
            return
        }
        onLeftClick?()
    }

    public override func rightMouseDown(with event: NSEvent) {
        showContextMenu(with: event)
    }

    private func showContextMenu(with event: NSEvent) {
        guard let menu = onBuildContextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
