#if DEBUG
import AppKit
import CIfSampler
import Foundation
import NetPulseShared

@MainActor
enum PreviewRenderer {
    static func renderAll(to outputDirPath: String) throws {
        let dirURL = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let savedLangRaw = UserDefaults.standard.object(forKey: L10n.languageDefaultsKey)
        defer {
            if let savedLangRaw {
                UserDefaults.standard.set(savedLangRaw, forKey: L10n.languageDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: L10n.languageDefaultsKey)
            }
        }

        try renderLocale(.zhHans, to: dirURL.appendingPathComponent("preview-zh.png"))
        try renderLocale(.en, to: dirURL.appendingPathComponent("preview-en.png"))
    }

    private static func renderLocale(_ lang: AppLanguage, to fileURL: URL) throws {
        L10n.current = lang
        let isZh = (lang == .zhHans)

        let canvasSize = NSSize(width: 1040, height: 844)
        let scale: CGFloat = 2.0
        guard let canvasRep = makeBitmapRep(size: canvasSize, scale: scale),
              let ctx = NSGraphicsContext(bitmapImageRep: canvasRep) else {
            throw NSError(domain: "PreviewRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext

        // 1. Wallpaper backdrop gradient
        drawWallpaperBackground(in: NSRect(origin: .zero, size: canvasSize), cg: cg)

        // 2. Top macOS menu bar strip
        let menuBarHeight: CGFloat = 30
        let menuBarRect = NSRect(x: 0, y: canvasSize.height - menuBarHeight, width: canvasSize.width, height: menuBarHeight)
        drawMenuBar(in: menuBarRect, isZh: isZh, cg: cg, scale: scale)

        // 3. Render real UI components into standalone 2x bitmap reps
        let snapshot = makeSampleSnapshot()
        let probeResult = NetworkProbeResult(
            direct: NetworkEndpointInfo(
                ip: "203.0.113.42",
                region: isZh ? "中国 · 上海" : "CN · Shanghai",
                latencyMs: 18
            ),
            proxy: NetworkEndpointInfo(
                ip: "198.51.100.18",
                region: isZh ? "日本 · 东京" : "JP · Tokyo",
                latencyMs: 64
            ),
            isProxyActive: true
        )
        let usage = makeSample24HUsage()
        let apps = makeSampleApps(isZh: isZh)

        let popoverSize = NSSize(width: 356, height: 682)
        let popoverRep = renderPopover(
            size: popoverSize,
            scale: scale,
            snapshot: snapshot,
            probeResult: probeResult,
            usage: usage,
            apps: apps
        )

        let prefsWC = PreferencesWindowController()
        let prefsSize = prefsWC.window?.contentView?.bounds.size ?? NSSize(width: 560, height: 730)
        let prefsRep = renderPreferences(prefsWC: prefsWC, size: prefsSize, scale: scale)

        // Layout coordinates (flipped bottom-left AppKit canvas)
        let leftX: CGFloat = 42
        let popoverY: CGFloat = canvasSize.height - menuBarHeight - 20 - popoverSize.height // top at y = 794
        let popoverRect = NSRect(origin: NSPoint(x: leftX, y: popoverY), size: popoverSize)

        // Draw Popover dark backdrop + drop shadow + clipped bitmap
        drawWindowCard(
            bitmap: popoverRep,
            rect: popoverRect,
            cornerRadius: 12,
            fillColor: NSColor(calibratedWhite: 0.13, alpha: 0.96),
            borderColor: NSColor.white.withAlphaComponent(0.14),
            cg: cg
        )

        // Draw floating window pill showcase beneath popover
        let floatingAreaRect = NSRect(
            x: leftX,
            y: 18,
            width: popoverSize.width,
            height: popoverY - 30
        )
        drawFloatingShowcase(in: floatingAreaRect, isZh: isZh, cg: cg, scale: scale)

        // Draw Preferences macOS Light window on right
        let titleBarH: CGFloat = 28
        let rightX: CGFloat = leftX + popoverSize.width + 40
        let prefsWindowHeight = prefsSize.height + titleBarH
        let prefsWindowY: CGFloat = canvasSize.height - menuBarHeight - 24 - prefsWindowHeight
        let prefsWindowRect = NSRect(x: rightX, y: prefsWindowY, width: prefsSize.width, height: prefsWindowHeight)
        drawPreferencesWindow(
            bitmap: prefsRep,
            windowRect: prefsWindowRect,
            titleBarHeight: titleBarH,
            title: isZh ? "NetPulse 偏好设置" : "NetPulse Preferences",
            cg: cg
        )

        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = canvasRep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "PreviewRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try pngData.write(to: fileURL, options: .atomic)
    }

    private static func makeBitmapRep(size: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
        let pxW = Int(size.width * scale)
        let pxH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        return rep
    }

    private static func renderViewOffscreen(
        _ view: NSView,
        size: NSSize,
        scale: CGFloat,
        appearanceName: NSAppearance.Name
    ) -> NSBitmapImageRep? {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = NSAppearance(named: appearanceName)
        win.isOpaque = false
        win.backgroundColor = .clear
        view.frame = NSRect(origin: .zero, size: size)
        win.contentView = view
        view.layoutSubtreeIfNeeded()

        guard let rep = makeBitmapRep(size: size, scale: scale),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSAppearance(named: appearanceName)?.performAsCurrentDrawingAppearance {
            view.displayIgnoringOpacity(view.bounds, in: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()

        win.contentView = nil
        win.orderOut(nil)
        return rep
    }

    private static func renderPopover(
        size: NSSize,
        scale: CGFloat,
        snapshot: np_if_snapshot_t,
        probeResult: NetworkProbeResult,
        usage: Today24HUsage,
        apps: [AppTrafficItem]
    ) -> NSBitmapImageRep {
        let darkAppearance = NSAppearance(named: .darkAqua)!
        var vc: PopoverViewController!
        var container: NSView!
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = darkAppearance
        win.isOpaque = false
        win.backgroundColor = .clear

        darkAppearance.performAsCurrentDrawingAppearance {
            vc = PopoverViewController()
            _ = vc.view
            container = NSView(frame: NSRect(origin: .zero, size: size))
            container.wantsLayer = false
            vc.view.frame = container.bounds
            vc.view.autoresizingMask = [.width, .height]
            container.addSubview(vc.view)
            win.contentView = container
            vc.applyPreviewData(snapshot: snapshot, probeResult: probeResult, hourlyUsage: usage, apps: apps)
            container.layoutSubtreeIfNeeded()
        }

        let rep = makeBitmapRep(size: size, scale: scale)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        darkAppearance.performAsCurrentDrawingAppearance {
            container.displayIgnoringOpacity(container.bounds, in: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()

        win.contentView = nil
        win.orderOut(nil)
        return rep
    }

    private static func renderPreferences(
        prefsWC: PreferencesWindowController,
        size: NSSize,
        scale: CGFloat
    ) -> NSBitmapImageRep {
        guard let contentView = prefsWC.window?.contentView else {
            return makeBitmapRep(size: size, scale: scale)!
        }
        prefsWC.window?.appearance = NSAppearance(named: .aqua)
        prefsWC.window?.contentView = nil
        let rep = renderViewOffscreen(contentView, size: size, scale: scale, appearanceName: .aqua)!
        prefsWC.window?.orderOut(nil)
        return rep
    }

    private static func drawWallpaperBackground(in rect: NSRect, cg: CGContext) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let colors = [
            NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.19, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.13, green: 0.19, blue: 0.28, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.08, green: 0.16, blue: 0.23, alpha: 1).cgColor
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.52, 1.0]) {
            cg.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: rect.maxY),
                end: CGPoint(x: rect.maxX, y: 0),
                options: []
            )
        }

        // Subtle ambient glow behind popover and window
        let glowColors = [
            NSColor(calibratedRed: 0.22, green: 0.52, blue: 0.96, alpha: 0.18).cgColor,
            NSColor.clear.cgColor
        ] as CFArray
        if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
            cg.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: rect.width * 0.26, y: rect.height * 0.62),
                startRadius: 20,
                endCenter: CGPoint(x: rect.width * 0.26, y: rect.height * 0.62),
                endRadius: 340,
                options: []
            )
        }
    }

    private static func drawMenuBar(in rect: NSRect, isZh: Bool, cg: CGContext, scale: CGFloat) {
        cg.saveGState()
        cg.setFillColor(NSColor(calibratedWhite: 0.09, alpha: 0.86).cgColor)
        cg.fill(rect)
        cg.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1))

        let leftAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        let boldAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        if let appleImg = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil) {
            let tinted = appleImg.tinted(with: .white)
            tinted.draw(in: NSRect(x: 18, y: rect.minY + 8, width: 13, height: 15))
        }
        ("NetPulse" as NSString).draw(at: NSPoint(x: 42, y: rect.minY + 7), withAttributes: boldAttrs)
        let menuTitles = isZh ? ["文件", "显示", "窗口", "帮助"] : ["File", "View", "Window", "Help"]
        var curX: CGFloat = 114
        for t in menuTitles {
            let ns = t as NSString
            ns.draw(at: NSPoint(x: curX, y: rect.minY + 7), withAttributes: leftAttrs)
            curX += ns.size(withAttributes: leftAttrs).width + 18
        }

        // Right side: Time + Wi-Fi + Control Center + actual StatusBarView
        let rightStr = isZh ? "周四 12:30" : "Thu 12:30" as NSString
        let timeSz = rightStr.size(withAttributes: leftAttrs)
        let timeX = rect.maxX - 18 - timeSz.width
        rightStr.draw(at: NSPoint(x: timeX, y: rect.minY + 7), withAttributes: leftAttrs)

        var iconRight = timeX - 14
        if let wifiImg = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil) {
            iconRight -= 16
            wifiImg.tinted(with: .white).draw(in: NSRect(x: iconRight, y: rect.minY + 8, width: 16, height: 14))
        }

        // Render live StatusBarView directly on dark menu bar pill (no opaque window fill)
        let statusW = StatusBarView.preferredWidth(compact: false, useBits: false, showArrows: false)
        let statusSize = NSSize(width: statusW, height: 22)
        let statusView = StatusBarView(frame: NSRect(origin: .zero, size: statusSize))
        statusView.update(
            rxBps: 13_212_057,
            txBps: 1_929_380,
            compact: false,
            useBits: false,
            dimIdle: false,
            highlightThresholdBps: 2 * 1024 * 1024,
            showArrows: false
        )
        let statusX = iconRight - 14 - statusW
        let pillRect = NSRect(x: statusX - 6, y: rect.minY + 3, width: statusW + 12, height: 24)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 5, cornerHeight: 5, transform: nil)
        cg.addPath(pillPath)
        cg.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        cg.fillPath()

        cg.saveGState()
        cg.translateBy(x: statusX, y: rect.minY + 4)
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            statusView.draw(statusView.bounds)
        }
        cg.restoreGState()
        cg.restoreGState()
    }

    private static func drawWindowCard(
        bitmap: NSBitmapImageRep,
        rect: NSRect,
        cornerRadius: CGFloat,
        fillColor: NSColor,
        borderColor: NSColor,
        cg: CGContext
    ) {
        cg.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: NSColor.black.withAlphaComponent(0.42).cgColor)
        cg.addPath(path)
        cg.setFillColor(fillColor.cgColor)
        cg.fillPath()
        cg.setShadow(offset: .zero, blur: 0, color: nil)

        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        bitmap.draw(in: rect)
        cg.restoreGState()

        cg.addPath(path)
        cg.setStrokeColor(borderColor.cgColor)
        cg.setLineWidth(1.0)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawFloatingShowcase(in rect: NSRect, isZh: Bool, cg: CGContext, scale: CGFloat) {
        cg.saveGState()
        let bgPath = CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        cg.addPath(bgPath)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.24).cgColor)
        cg.fillPath()
        cg.addPath(bgPath)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        cg.setLineWidth(1.0)
        cg.strokePath()

        let title = (isZh
            ? "悬浮窗模式（可独立开关 · 可拖动 · 点击展开应用列表）"
            : "Floating Window (Toggleable · Draggable · Click for Apps)") as NSString
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.84)
        ]
        let titleSz = title.size(withAttributes: titleAttrs)
        title.draw(at: NSPoint(x: rect.minX + (rect.width - titleSz.width) * 0.5, y: rect.maxY - 22), withAttributes: titleAttrs)

        // Show 2 FloatingSpeedView styles side by side: minimal pill & with arrows
        let pillH: CGFloat = 34
        let pill1W = FloatingSpeedView.preferredWidth(compact: false, useBits: false, showArrows: false)
        let pill2W = FloatingSpeedView.preferredWidth(compact: true, useBits: false, showArrows: true)
        let gap: CGFloat = 22
        let totalW = pill1W + pill2W + gap
        let startX = rect.minX + (rect.width - totalW) * 0.5
        let pillY = rect.minY + 14

        drawFloatingPill(
            at: NSPoint(x: startX, y: pillY),
            size: NSSize(width: pill1W, height: pillH),
            compact: false,
            showArrows: false,
            scale: scale,
            cg: cg
        )
        drawFloatingPill(
            at: NSPoint(x: startX + pill1W + gap, y: pillY),
            size: NSSize(width: pill2W, height: pillH),
            compact: true,
            showArrows: true,
            scale: scale,
            cg: cg
        )
        cg.restoreGState()
    }

    private static func drawFloatingPill(
        at origin: NSPoint,
        size: NSSize,
        compact: Bool,
        showArrows: Bool,
        scale: CGFloat,
        cg: CGContext
    ) {
        let view = FloatingSpeedView(frame: NSRect(origin: .zero, size: size))
        view.update(
            rxBps: 13_212_057,
            txBps: 1_929_380,
            compact: compact,
            useBits: false,
            dimIdle: false,
            highlightThresholdBps: 2 * 1024 * 1024,
            showArrows: showArrows
        )
        guard let rep = renderViewOffscreen(view, size: size, scale: scale, appearanceName: .aqua) else { return }
        let pillRect = NSRect(origin: origin, size: size)
        drawWindowCard(
            bitmap: rep,
            rect: pillRect,
            cornerRadius: 10,
            fillColor: NSColor(calibratedWhite: 0.94, alpha: 0.94),
            borderColor: NSColor.white.withAlphaComponent(0.55),
            cg: cg
        )
    }

    private static func drawPreferencesWindow(
        bitmap: NSBitmapImageRep,
        windowRect: NSRect,
        titleBarHeight: CGFloat,
        title: String,
        cg: CGContext
    ) {
        cg.saveGState()
        let path = CGPath(roundedRect: windowRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: NSColor.black.withAlphaComponent(0.40).cgColor)
        cg.addPath(path)
        cg.setFillColor(NSColor(calibratedWhite: 0.95, alpha: 1).cgColor)
        cg.fillPath()
        cg.setShadow(offset: .zero, blur: 0, color: nil)

        cg.saveGState()
        cg.addPath(path)
        cg.clip()

        // Title bar strip
        let titleBarRect = NSRect(
            x: windowRect.minX,
            y: windowRect.maxY - titleBarHeight,
            width: windowRect.width,
            height: titleBarHeight
        )
        cg.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 1).cgColor)
        cg.fill(titleBarRect)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.08).cgColor)
        cg.fill(CGRect(x: titleBarRect.minX, y: titleBarRect.minY, width: titleBarRect.width, height: 1))

        // Traffic lights
        let lightColors: [NSColor] = [
            NSColor(calibratedRed: 1.0, green: 0.37, blue: 0.34, alpha: 1),
            NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.18, alpha: 1),
            NSColor(calibratedRed: 0.15, green: 0.78, blue: 0.25, alpha: 1)
        ]
        for (idx, color) in lightColors.enumerated() {
            let dotRect = CGRect(
                x: titleBarRect.minX + 14 + CGFloat(idx) * 20,
                y: titleBarRect.minY + (titleBarHeight - 12) * 0.5,
                width: 12,
                height: 12
            )
            cg.setFillColor(color.cgColor)
            cg.fillEllipse(in: dotRect)
        }

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.15, alpha: 1)
        ]
        let nsTitle = title as NSString
        let sz = nsTitle.size(withAttributes: titleAttrs)
        nsTitle.draw(
            at: NSPoint(x: titleBarRect.midX - sz.width * 0.5, y: titleBarRect.minY + (titleBarHeight - sz.height) * 0.5),
            withAttributes: titleAttrs
        )

        // Content bitmap
        let contentRect = NSRect(
            x: windowRect.minX,
            y: windowRect.minY,
            width: windowRect.width,
            height: windowRect.height - titleBarHeight
        )
        bitmap.draw(in: contentRect)
        cg.restoreGState()

        cg.addPath(path)
        cg.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
        cg.setLineWidth(1.0)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func makeSampleSnapshot() -> np_if_snapshot_t {
        var snap = np_if_snapshot_t()
        snap.rx_bps = 13_212_057     // ~12.6 MB/s
        snap.tx_bps = 1_929_380      // ~1.84 MB/s
        snap.total_rx = 1_890_000_000
        snap.total_tx = 312_000_000
        snap.avg_rx_bps = 8_640_000
        snap.avg_tx_bps = 1_210_000

        withUnsafeMutableBytes(of: &snap.active_iface) { raw in
            _ = "en0".utf8CString.withUnsafeBytes { src in
                memcpy(raw.baseAddress!, src.baseAddress!, min(raw.count, src.count))
            }
        }
        withUnsafeMutableBytes(of: &snap.active_ip) { raw in
            _ = "192.168.1.28".utf8CString.withUnsafeBytes { src in
                memcpy(raw.baseAddress!, src.baseAddress!, min(raw.count, src.count))
            }
        }

        let rxCurve: [UInt64] = [
            1_400_000, 1_800_000, 2_100_000, 3_200_000, 4_800_000, 6_100_000, 5_400_000, 7_200_000,
            8_900_000, 11_400_000, 10_200_000, 9_500_000, 12_100_000, 14_300_000, 13_600_000, 11_800_000,
            9_200_000, 8_400_000, 10_600_000, 12_900_000, 15_200_000, 16_100_000, 14_500_000, 12_300_000,
            10_900_000, 9_800_000, 11_200_000, 13_400_000, 14_800_000, 12_700_000, 11_400_000, 10_100_000,
            12_600_000, 14_200_000, 15_900_000, 14_100_000, 12_800_000, 11_600_000, 10_200_000, 9_400_000,
            10_800_000, 12_400_000, 13_900_000, 15_600_000, 16_400_000, 14_900_000, 13_100_000, 11_900_000,
            12_500_000, 13_800_000, 15_100_000, 14_400_000, 13_600_000, 12_900_000, 14_100_000, 15_300_000,
            14_700_000, 13_800_000, 13_400_000, 13_212_057
        ]
        let txCurve: [UInt64] = [
            220_000, 290_000, 340_000, 480_000, 610_000, 740_000, 690_000, 880_000,
            1_050_000, 1_320_000, 1_180_000, 940_000, 1_240_000, 1_510_000, 1_430_000, 1_260_000,
            980_000, 860_000, 1_120_000, 1_440_000, 1_780_000, 1_950_000, 1_720_000, 1_410_000,
            1_220_000, 1_080_000, 1_310_000, 1_590_000, 1_840_000, 1_620_000, 1_380_000, 1_190_000,
            1_460_000, 1_710_000, 1_980_000, 1_750_000, 1_530_000, 1_360_000, 1_140_000, 1_020_000,
            1_280_000, 1_540_000, 1_790_000, 2_050_000, 2_180_000, 1_890_000, 1_640_000, 1_420_000,
            1_510_000, 1_760_000, 1_960_000, 1_880_000, 1_690_000, 1_580_000, 1_820_000, 2_040_000,
            1_970_000, 1_860_000, 1_910_000, 1_929_380
        ]

        snap.history_count = UInt32(NP_HISTORY_LEN)
        withUnsafeMutablePointer(to: &snap.history) { tuplePtr in
            tuplePtr.withMemoryRebound(to: np_speed_point_t.self, capacity: Int(NP_HISTORY_LEN)) { arr in
                for i in 0..<Int(NP_HISTORY_LEN) {
                    arr[i].rx_bps = rxCurve[i]
                    arr[i].tx_bps = txCurve[i]
                    arr[i].timestamp_ms = Int64(i * 1000)
                }
            }
        }
        return snap
    }

    private static func makeSample24HUsage() -> Today24HUsage {
        let rxMB: [UInt64] = [
            120, 85, 40, 25, 18, 22, 65, 190, 620, 1450, 2180, 1820,
            2640, 1950, 2890, 2410, 1780, 0, 0, 0, 0, 0, 0, 0
        ]
        let txMB: [UInt64] = [
            18, 12, 6, 4, 3, 5, 14, 38, 110, 280, 410, 320,
            520, 390, 610, 480, 340, 0, 0, 0, 0, 0, 0, 0
        ]
        let hours = zip(rxMB, txMB).map { (rx: $0 * 1024 * 1024, tx: $1 * 1024 * 1024) }
        return Today24HUsage(
            hours: hours,
            totalRx: hours.reduce(0) { $0 + $1.rx },
            totalTx: hours.reduce(0) { $0 + $1.tx },
            currentHourIndex: 16
        )
    }

    private static func makeSampleApps(isZh: Bool) -> [AppTrafficItem] {
        let safariPath = FileManager.default.fileExists(atPath: "/Applications/Safari.app")
            ? "/Applications/Safari.app"
            : "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
        let terminalPath = "/System/Applications/Utilities/Terminal.app"
        let finderPath = "/System/Library/CoreServices/Finder.app"
        let xcodePath = FileManager.default.fileExists(atPath: "/Applications/Xcode.app")
            ? "/Applications/Xcode.app"
            : ""

        return [
            AppTrafficItem(
                appKey: safariPath,
                appName: "Safari",
                bundlePath: safariPath,
                rxBps: 8_520_000,
                txBps: 420_000,
                totalRx: 9_840_000_000,
                totalTx: 890_000_000,
                isProxy: false,
                isSystem: false,
                procCount: 4
            ),
            AppTrafficItem(
                appKey: "xcode",
                appName: "Xcode",
                bundlePath: xcodePath,
                rxBps: 2_340_000,
                txBps: 610_000,
                totalRx: 4_120_000_000,
                totalTx: 1_140_000_000,
                isProxy: false,
                isSystem: false,
                procCount: 2
            ),
            AppTrafficItem(
                appKey: terminalPath,
                appName: isZh ? "终端" : "Terminal",
                bundlePath: terminalPath,
                rxBps: 1_850_000,
                txBps: 540_000,
                totalRx: 2_650_000_000,
                totalTx: 780_000_000,
                isProxy: false,
                isSystem: false,
                procCount: 1
            ),
            AppTrafficItem(
                appKey: "verge-mihomo",
                appName: "verge-mihomo",
                bundlePath: "",
                rxBps: 1_620_000,
                txBps: 490_000,
                totalRx: 6_410_000_000,
                totalTx: 1_230_000_000,
                isProxy: true,
                isSystem: false,
                procCount: 1
            ),
            AppTrafficItem(
                appKey: finderPath,
                appName: isZh ? "访达" : "Finder",
                bundlePath: finderPath,
                rxBps: 124_000,
                txBps: 42_000,
                totalRx: 480_000_000,
                totalTx: 135_000_000,
                isProxy: false,
                isSystem: false,
                procCount: 1
            )
        ]
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let out = NSImage(size: size)
        out.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        color.set()
        rect.fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }
}
#endif
