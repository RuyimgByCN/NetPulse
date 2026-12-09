import AppKit
import CNetCore

enum NetPulseColors {
    static let uploadPink = NSColor(srgbRed: 1.0, green: 0.09, blue: 0.37, alpha: 1.0)
    static let downloadGreen = NSColor(srgbRed: 0.0, green: 0.78, blue: 0.33, alpha: 1.0)
    static let accentBlue = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
}

@MainActor
final class SingleSeriesSparklineView: NSView {
    private let strokeColor: NSColor
    private var values: [UInt64] = []
    private var maxVal: UInt64 = 1024

    init(color: NSColor) {
        self.strokeColor = color
        super.init(frame: .zero)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(values: [UInt64]) {
        self.values = values
        self.maxVal = max(values.max() ?? 0, 1024)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let padX: CGFloat = 2
        let padTop: CGFloat = 4
        let padBottom: CGFloat = 3
        let rect = NSRect(
            x: padX,
            y: padBottom,
            width: max(1, bounds.width - padX * 2),
            height: max(1, bounds.height - padTop - padBottom)
        )

        if values.count < 2 {
            ctx.setStrokeColor(strokeColor.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: rect.minX, y: rect.minY))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            ctx.strokePath()
            return
        }

        let totalSlots = max(Int(NP_HISTORY_LEN) - 1, 1)
        let startSlot = max(0, totalSlots - (values.count - 1))
        let denom = Double(max(maxVal, 1))

        let linePath = CGMutablePath()
        let fillPath = CGMutablePath()

        var firstPt = CGPoint.zero
        var lastPt = CGPoint.zero

        for (idx, v) in values.enumerated() {
            let x = rect.minX + rect.width * CGFloat(startSlot + idx) / CGFloat(totalSlots)
            let ratio = min(1.0, max(0.0, Double(v) / denom))
            let y = rect.minY + rect.height * CGFloat(ratio)
            let pt = CGPoint(x: x, y: y)
            if idx == 0 {
                firstPt = pt
                if startSlot > 0 {
                    let leadPt = CGPoint(x: rect.minX, y: rect.minY)
                    linePath.move(to: leadPt)
                    linePath.addLine(to: pt)
                    fillPath.move(to: leadPt)
                    fillPath.addLine(to: pt)
                } else {
                    linePath.move(to: pt)
                    fillPath.move(to: CGPoint(x: pt.x, y: rect.minY))
                    fillPath.addLine(to: pt)
                }
            } else {
                linePath.addLine(to: pt)
                fillPath.addLine(to: pt)
            }
            lastPt = pt
        }

        fillPath.addLine(to: CGPoint(x: lastPt.x, y: rect.minY))
        fillPath.addLine(to: CGPoint(x: startSlot > 0 ? rect.minX : firstPt.x, y: rect.minY))
        fillPath.closeSubpath()

        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.clip()
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                strokeColor.withAlphaComponent(0.35).cgColor,
                strokeColor.withAlphaComponent(0.03).cgColor
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.minX, y: rect.maxY),
                end: CGPoint(x: rect.minX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(linePath)
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

@MainActor
final class HourlyUsageBarsView: NSView {
    private let barColor: NSColor
    private var hourlyValues: [UInt64] = Array(repeating: 0, count: 24)
    private var currentHourIndex: Int = 0

    init(color: NSColor) {
        self.barColor = color
        super.init(frame: .zero)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(values: [UInt64], currentHourIndex: Int) {
        self.hourlyValues = values.count == 24 ? values : Array(repeating: 0, count: 24)
        self.currentHourIndex = max(0, min(23, currentHourIndex))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let padTop: CGFloat = 4
        let padBottom: CGFloat = 15
        let plot = NSRect(
            x: 0,
            y: padBottom,
            width: max(1, bounds.width),
            height: max(1, bounds.height - padTop - padBottom)
        )

        // Subtle dotted horizontal grid lines
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.separatorColor.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1.0)
        let dashLengths: [CGFloat] = [1.5, 4.0]
        ctx.setLineDash(phase: 0, lengths: dashLengths)
        for frac in [0.33, 0.66, 1.0] {
            let y = plot.minY + plot.height * CGFloat(frac)
            ctx.move(to: CGPoint(x: plot.minX, y: y))
            ctx.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        ctx.strokePath()
        ctx.restoreGState()

        let maxVal = max(hourlyValues.max() ?? 0, 1)
        let slotW = plot.width / 24.0
        let barW = max(2.5, slotW * 0.66)
        let radius = min(2.2, barW * 0.5)
        let minStub: CGFloat = 5.0

        for hour in 0..<24 {
            let x = plot.minX + CGFloat(hour) * slotW + (slotW - barW) * 0.5
            let val = hourlyValues[hour]
            let isElapsed = hour <= currentHourIndex

            let h: CGFloat
            if isElapsed {
                let scaled = plot.height * CGFloat(Double(val) / Double(maxVal))
                h = max(minStub, scaled)
            } else {
                h = minStub
            }

            let barRect = CGRect(x: x, y: plot.minY, width: barW, height: min(plot.height, h))
            let path = CGPath(roundedRect: barRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor((isElapsed ? barColor : NSColor.quaternaryLabelColor).cgColor)
            ctx.fillPath()
        }

        // Bottom axis labels: 0H, 12H, 24H
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        ("0H" as NSString).draw(at: NSPoint(x: 0, y: 0), withAttributes: attrs)

        let midStr = "12H" as NSString
        let midSz = midStr.size(withAttributes: attrs)
        midStr.draw(at: NSPoint(x: (bounds.width - midSz.width) * 0.5, y: 0), withAttributes: attrs)

        let endStr = "24H" as NSString
        let endSz = endStr.size(withAttributes: attrs)
        endStr.draw(at: NSPoint(x: bounds.width - endSz.width, y: 0), withAttributes: attrs)
    }
}

@MainActor
final class DottedDividerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 3)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.separatorColor.withAlphaComponent(0.55).cgColor)
        let dotSize: CGFloat = 1.8
        let spacing: CGFloat = 5.5
        let y = (bounds.height - dotSize) * 0.5
        var x: CGFloat = 0
        while x + dotSize <= bounds.width {
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: dotSize, height: dotSize))
            x += spacing
        }
    }
}
