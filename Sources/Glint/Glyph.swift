import AppKit

/// Glint's own mark: two frame corners with a spark being caught between them.
enum Glyph {
    static func path(in r: CGRect) -> (frame: CGPath, spark: CGPath) {
        let s = r.width, f = CGMutablePath(), k = CGMutablePath()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        f.move(to: p(0.08, 0.52)); f.addLine(to: p(0.08, 0.2)); f.addQuadCurve(to: p(0.2, 0.08), control: p(0.08, 0.08)); f.addLine(to: p(0.52, 0.08))
        f.move(to: p(0.48, 0.92)); f.addLine(to: p(0.8, 0.92)); f.addQuadCurve(to: p(0.92, 0.8), control: p(0.92, 0.92)); f.addLine(to: p(0.92, 0.48))
        let c = p(0.5, 0.5), o = 0.25 * s, i = 0.075 * s
        k.move(to: CGPoint(x: c.x, y: c.y + o))
        for n in 1..<8 {
            let a = CGFloat.pi / 2 + CGFloat(n) * .pi / 4, d = n % 2 == 0 ? o : i
            k.addLine(to: CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d))
        }
        k.closeSubpath()
        return (f, k)
    }
    static func menuBar() -> NSImage {
        let img = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let g = path(in: r.insetBy(dx: 2, dy: 2))
            c.setLineWidth(1.6); c.setLineCap(.round)
            c.addPath(g.frame); c.strokePath()
            c.addPath(g.spark); c.fillPath()
            return true
        }
        img.isTemplate = true
        return img
    }
    /// The app icon at any pixel size.
    static func icon(_ px: Int) -> CGImage? {
        let s = CGFloat(px), space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let tile = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        c.addPath(CGPath(roundedRect: tile, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.09, green: 0.42, blue: 0.4, alpha: 1), CGColor(srgbRed: 0.04, green: 0.2, blue: 0.24, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
        let m = path(in: tile.insetBy(dx: s * 0.17, dy: s * 0.17))
        c.setStrokeColor(CGColor(srgbRed: 0.95, green: 0.98, blue: 0.96, alpha: 1)); c.setLineWidth(s * 0.05); c.setLineCap(.round)
        c.addPath(m.frame); c.strokePath()
        c.setFillColor(CGColor(srgbRed: 1, green: 0.72, blue: 0.25, alpha: 1)); c.addPath(m.spark); c.fillPath()
        return c.makeImage()
    }
}
