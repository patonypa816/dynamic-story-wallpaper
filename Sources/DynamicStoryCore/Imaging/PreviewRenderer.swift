import CoreGraphics
import CoreText
import Foundation

public struct ContactSheetEntry: Sendable {
    public let frameID: String
    public let timeLabel: String
    public let status: QAStatus?
    public let image: CGImage?

    public init(frameID: String, timeLabel: String, status: QAStatus?, image: CGImage?) {
        self.frameID = frameID
        self.timeLabel = timeLabel
        self.status = status
        self.image = image
    }
}

/// Renders safe-area inspection overlays and multi-frame contact sheets for both humans and multimodal agents.
public enum PreviewRenderer {
    public static func renderSafeAreaOverlay(
        image: CGImage,
        label: String? = nil
    ) throws -> CGImage {
        let w = image.width
        let h = image.height
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: ImageCodec.srgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImagingError.failedToCreateContext(w, h)
        }

        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(image, in: bounds)
        drawSafeAreaGuides(in: ctx, rect: bounds, showLabels: true)

        if let label, !label.isEmpty {
            let fontSize = max(14.0, CGFloat(h) * 0.022)
            drawBadge(in: ctx, text: label, origin: CGPoint(x: CGFloat(w) * 0.02, y: CGFloat(h) - fontSize * 2.2), fontSize: fontSize)
        }

        guard let out = ctx.makeImage() else {
            throw ImagingError.failedToCreateImage
        }
        return out
    }

    public static func renderContactSheet(
        entries: [ContactSheetEntry],
        title: String,
        includeSafeArea: Bool = true,
        targetWidth: Int = 2400
    ) throws -> CGImage {
        let count = max(1, entries.count)
        let cols = count <= 2 ? count : (count <= 4 ? 2 : (count <= 9 ? 3 : 4))
        let rows = Int(ceil(Double(count) / Double(cols)))

        let outerPadding: CGFloat = 32
        let headerHeight: CGFloat = 56
        let gap: CGFloat = 20
        let cellCaptionHeight: CGFloat = 34

        let usableW = CGFloat(targetWidth) - outerPadding * 2 - gap * CGFloat(cols - 1)
        let cellW = floor(usableW / CGFloat(cols))
        let cellImageH = floor(cellW * 9.0 / 16.0)
        let cellTotalH = cellImageH + cellCaptionHeight
        let totalH = Int(outerPadding * 2 + headerHeight + CGFloat(rows) * cellTotalH + CGFloat(max(0, rows - 1)) * gap)

        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: ImageCodec.srgbColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImagingError.failedToCreateContext(targetWidth, totalH)
        }

        // Dark neutral studio backdrop
        ctx.setFillColor(CGColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: totalH))

        // Header bar text
        let headerText = "\(title)  •  \(entries.count) frames\(includeSafeArea ? "  •  macOS Safe Area + 16:10 Guides" : "")"
        drawText(
            in: ctx,
            text: headerText,
            origin: CGPoint(x: outerPadding, y: CGFloat(totalH) - outerPadding - 32),
            fontSize: 24,
            color: CGColor(red: 0.94, green: 0.95, blue: 0.98, alpha: 1.0)
        )

        for (idx, entry) in entries.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let x = outerPadding + CGFloat(col) * (cellW + gap)
            let topY = CGFloat(totalH) - outerPadding - headerHeight - CGFloat(row) * (cellTotalH + gap)
            let imgRect = CGRect(x: x, y: topY - cellImageH, width: cellW, height: cellImageH)
            let captionY = imgRect.minY - cellCaptionHeight

            // Cell frame background
            ctx.setFillColor(CGColor(red: 0.15, green: 0.16, blue: 0.20, alpha: 1.0))
            ctx.fill(CGRect(x: x, y: captionY, width: cellW, height: cellTotalH))

            if let img = entry.image {
                ctx.saveGState()
                ctx.interpolationQuality = .high
                ctx.draw(img, in: imgRect)
                if includeSafeArea {
                    drawSafeAreaGuides(in: ctx, rect: imgRect, showLabels: false)
                }
                ctx.restoreGState()
            } else {
                drawText(
                    in: ctx,
                    text: "MISSING FRAME",
                    origin: CGPoint(x: imgRect.midX - 65, y: imgRect.midY - 8),
                    fontSize: 16,
                    color: CGColor(red: 0.95, green: 0.45, blue: 0.45, alpha: 1.0)
                )
            }

            // Status indicator dot + caption
            let statusColor = color(for: entry.status)
            ctx.setFillColor(statusColor)
            ctx.fillEllipse(in: CGRect(x: x + 10, y: captionY + 11, width: 12, height: 12))

            let statusTag = entry.status.map { " [\($0.rawValue)]" } ?? ""
            drawText(
                in: ctx,
                text: "\(entry.timeLabel)  \(entry.frameID)\(statusTag)",
                origin: CGPoint(x: x + 28, y: captionY + 9),
                fontSize: 15,
                color: CGColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1.0)
            )
        }

        guard let out = ctx.makeImage() else {
            throw ImagingError.failedToCreateImage
        }
        return out
    }

    // MARK: - Drawing Helpers

    private static func drawSafeAreaGuides(in ctx: CGContext, rect: CGRect, showLabels: Bool) {
        ctx.saveGState()
        let lineWidth = max(1.5, rect.height * 0.0025)

        // 1. Top macOS menu bar (~3.5% height) + centered notch cue
        let menuH = rect.height * 0.038
        ctx.setFillColor(CGColor(red: 0.98, green: 0.35, blue: 0.35, alpha: 0.22))
        ctx.fill(CGRect(x: rect.minX, y: rect.maxY - menuH, width: rect.width, height: menuH))
        let notchW = rect.width * 0.13
        let notchH = rect.height * 0.045
        ctx.setFillColor(CGColor(red: 0.98, green: 0.25, blue: 0.25, alpha: 0.40))
        ctx.fill(CGRect(x: rect.midX - notchW / 2.0, y: rect.maxY - notchH, width: notchW, height: notchH))

        // 2. Bottom Dock zone (~11% height)
        let dockH = rect.height * 0.11
        ctx.setFillColor(CGColor(red: 0.98, green: 0.65, blue: 0.20, alpha: 0.22))
        ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: dockH))

        // 3. Right desktop icon column (~8% width)
        let iconW = rect.width * 0.08
        ctx.setFillColor(CGColor(red: 0.30, green: 0.70, blue: 0.98, alpha: 0.14))
        ctx.fill(CGRect(x: rect.maxX - iconW, y: rect.minY + dockH, width: iconW, height: rect.height - dockH - menuH))

        // 4. 16:10 MacBook built-in display crop lines (5% left/right margin on 16:9 canvas)
        let cropInset = rect.width * 0.05
        ctx.setStrokeColor(CGColor(red: 0.25, green: 0.95, blue: 0.65, alpha: 0.85))
        ctx.setLineWidth(lineWidth)
        ctx.setLineDash(phase: 0, lengths: [lineWidth * 4, lineWidth * 3])
        ctx.stroke(CGRect(x: rect.minX + cropInset, y: rect.minY, width: rect.width - cropInset * 2, height: rect.height))

        // 5. Inner core subject safe area box
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.65))
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.stroke(CGRect(
            x: rect.minX + cropInset,
            y: rect.minY + dockH,
            width: rect.width - cropInset - max(cropInset, iconW),
            height: rect.height - dockH - menuH
        ))

        if showLabels {
            let fontSize = max(12.0, rect.height * 0.018)
            drawBadge(in: ctx, text: "Menu Bar / Notch", origin: CGPoint(x: rect.minX + cropInset + 8, y: rect.maxY - menuH - fontSize * 1.4), fontSize: fontSize)
            drawBadge(in: ctx, text: "Dock Safe Margin", origin: CGPoint(x: rect.minX + cropInset + 8, y: rect.minY + dockH + 8), fontSize: fontSize)
            drawBadge(in: ctx, text: "16:10 Crop Line", origin: CGPoint(x: rect.minX + cropInset + 8, y: rect.midY), fontSize: fontSize)
        }

        ctx.restoreGState()
    }

    private static func drawBadge(in ctx: CGContext, text: String, origin: CGPoint, fontSize: CGFloat) {
        let paddingX: CGFloat = 8
        let paddingY: CGFloat = 4
        let approxWidth = CGFloat(text.count) * fontSize * 0.62 + paddingX * 2
        let height = fontSize * 1.35 + paddingY * 2
        ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.72))
        ctx.fill(CGRect(x: origin.x, y: origin.y, width: approxWidth, height: height))
        drawText(
            in: ctx,
            text: text,
            origin: CGPoint(x: origin.x + paddingX, y: origin.y + paddingY + 2),
            fontSize: fontSize,
            color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.95)
        )
    }

    private static func drawText(in ctx: CGContext, text: String, origin: CGPoint, fontSize: CGFloat, color: CGColor) {
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = origin
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func color(for status: QAStatus?) -> CGColor {
        switch status {
        case .passed:
            return CGColor(red: 0.22, green: 0.85, blue: 0.45, alpha: 1.0)
        case .autoAligned, .needsAutoAlign:
            return CGColor(red: 0.96, green: 0.76, blue: 0.20, alpha: 1.0)
        case .rejected, .missing:
            return CGColor(red: 0.95, green: 0.32, blue: 0.32, alpha: 1.0)
        case nil:
            return CGColor(red: 0.55, green: 0.60, blue: 0.68, alpha: 1.0)
        }
    }
}
