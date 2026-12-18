import CoreGraphics
import CoreText
import Foundation

public enum Renderer {
    /// Draws `items` over `base` at full pixel size.
    public static func render(base: CGImage, scale: CGFloat, items: [Annotation]) -> CGImage? {
        if items.isEmpty { return base }
        let w = base.width, h = base.height
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        drawImage(base, in: CGRect(x: 0, y: 0, width: CGFloat(w) / scale, height: CGFloat(h) / scale), ctx)
        draw(items, base: base, scale: scale, in: ctx)
        return ctx.makeImage()
    }

    /// `ctx` must already use points with y pointing down, origin at the image's top left.
    /// With `overlay`, `ctx` is a clear layer above the image, so only the parts a highlighter tints are copied in.
    public static func draw(_ items: [Annotation], base: CGImage, scale: CGFloat, overlay: Bool = false, in ctx: CGContext) {
        if overlay {
            for a in items {
                guard case .highlighter = a.shape else { continue }
                ctx.saveGState()
                ctx.clip(to: a.bounds)
                drawImage(base, in: CGRect(x: 0, y: 0, width: CGFloat(base.width) / scale, height: CGFloat(base.height) / scale), ctx)
                ctx.restoreGState()
            }
        }
        // Blur goes first so arrows and text stay sharp on top of it.
        for a in items { if case .blur(let r) = a.shape { blur(r, base: base, scale: scale, ctx) } }
        for a in items { draw(a, in: ctx) }
    }

    public static func drawImage(_ image: CGImage, in r: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private static func draw(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch a.shape {
        case .line(let p, let q):
            ctx.move(to: p); ctx.addLine(to: q); ctx.strokePath()
        case .arrow(let p, let q):
            arrow(from: p, to: q, width: a.width, ctx)
        case .box(let r):
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(3, r.width / 2), cornerHeight: min(3, r.height / 2), transform: nil))
            ctx.strokePath()
        case .circle(let r):
            ctx.strokeEllipse(in: r)
        case .pen(let pts):
            ctx.addPath(smooth(pts)); ctx.strokePath()
        case .highlighter(let pts):
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(a.color.withAlpha(0.45).cgColor)
            ctx.addPath(smooth(pts)); ctx.strokePath()
        case .text(let s, let o):
            text(s, at: o, fontSize: a.fontSize, color: a.color, ctx)
        case .step(let n, let c):
            ctx.fillEllipse(in: a.bounds)
            let size = a.stepRadius * 1.15, label = String(n)
            let t = textSize(label, fontSize: size)
            text(label, at: CGPoint(x: c.x - t.width / 2, y: c.y - t.height / 2), fontSize: size,
                 color: a.color.isLight ? RGBA(0, 0, 0) : RGBA(1, 1, 1), ctx)
        case .blur:
            break
        }
    }

    /// A tapered shaft that grows into the head, drawn as one filled shape.
    private static func arrow(from p: CGPoint, to q: CGPoint, width w: CGFloat, _ ctx: CGContext) {
        let len = p.distance(to: q)
        guard len > 0.5 else { return }
        let head = min(w * 4 + 6, len * 0.7), half = head * 0.55, neck = min(w * 0.75, half * 0.6), tail = neck * 0.35
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: atan2(q.y - p.y, q.x - p.x))
        ctx.move(to: CGPoint(x: 0, y: -tail))
        ctx.addLine(to: CGPoint(x: len - head * 0.85, y: -neck))
        ctx.addLine(to: CGPoint(x: len - head, y: -half))
        ctx.addLine(to: CGPoint(x: len, y: 0))
        ctx.addLine(to: CGPoint(x: len - head, y: half))
        ctx.addLine(to: CGPoint(x: len - head * 0.85, y: neck))
        ctx.addLine(to: CGPoint(x: 0, y: tail))
        ctx.closePath()
        ctx.fillPath()
    }

    private static func smooth(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count < 3 { path.addLine(to: pts.last!); return path }
        for i in 1..<(pts.count - 1) {
            path.addQuadCurve(to: CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2), control: pts[i])
        }
        path.addLine(to: pts.last!)
        return path
    }

    // MARK: Text

    public static func font(_ size: CGFloat) -> CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)! }

    private static func lines(_ s: String, _ size: CGFloat, _ color: CGColor?) -> [CTLine] {
        var attrs: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font(size)]
        if let color { attrs[.init(kCTForegroundColorAttributeName as String)] = color }
        return s.components(separatedBy: "\n").map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attrs)) }
    }
    private static func metrics(_ size: CGFloat) -> (ascent: CGFloat, height: CGFloat) {
        let f = font(size), a = CTFontGetAscent(f)
        return (a, (a + CTFontGetDescent(f) + CTFontGetLeading(f)).rounded(.up))
    }
    public static func textSize(_ s: String, fontSize: CGFloat) -> CGSize {
        let ls = lines(s, fontSize, nil)
        let w = ls.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }.max() ?? 0
        return CGSize(width: w.rounded(.up), height: metrics(fontSize).height * CGFloat(ls.count))
    }
    private static func text(_ s: String, at o: CGPoint, fontSize: CGFloat, color: RGBA, _ ctx: CGContext) {
        let m = metrics(fontSize)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, line) in lines(s, fontSize, color.cgColor).enumerated() {
            ctx.textPosition = CGPoint(x: o.x, y: o.y + m.ascent + CGFloat(i) * m.height)
            CTLineDraw(line, ctx)
        }
    }

    // MARK: Blur

    /// Covers the area with a mosaic built only from colours just outside it plus a fixed pattern.
    /// Nothing is read from inside, so the hidden content can't be worked out from the result.
    private static func blur(_ r: CGRect, base: CGImage, scale: CGFloat, _ ctx: CGContext) {
        let full = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
            .integral.intersection(full)
        guard !px.isNull, px.width >= 1, px.height >= 1 else { return }
        let patch = 6 * scale
        func sample(_ x: CGFloat, _ y: CGFloat) -> SIMD3<Double>? {
            average(base, CGRect(x: x, y: y, width: patch, height: patch).intersection(full))
        }
        let found = [sample(px.minX - patch, px.minY - patch), sample(px.maxX, px.minY - patch),
                     sample(px.minX - patch, px.maxY), sample(px.maxX, px.maxY)]
        let known = found.compactMap { $0 }
        let fallback = known.isEmpty ? SIMD3(repeating: 0.6) : known.reduce(SIMD3(repeating: 0), +) / Double(known.count)
        let corner = found.map { $0 ?? fallback }

        let cell = 10 * scale
        let cols = max(1, Int((px.width / cell).rounded(.up))), rows = max(1, Int((px.height / cell).rounded(.up)))
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setBlendMode(.copy)   // Replaces pixels, so nothing shows through from below.
        ctx.setShouldAntialias(false)
        for row in 0..<rows {
            for col in 0..<cols {
                let u = (Double(col) + 0.5) / Double(cols), v = (Double(row) + 0.5) / Double(rows)
                var c = (corner[0] * (1 - u) + corner[1] * u) * (1 - v) + (corner[2] * (1 - u) + corner[3] * u) * v
                var h = UInt32(truncatingIfNeeded: col &* 73_856_093 ^ row &* 19_349_663) &+ 0x9E37_79B9   // Position only.
                h = (h ^ (h >> 15)) &* 0x85EB_CA6B; h ^= h >> 13
                let noise = Double(h % 17) / 16
                let light = c.x * 0.3 + c.y * 0.59 + c.z * 0.11
                c += SIMD3(repeating: (light > 0.5 ? -1 : 1) * (0.06 + noise * 0.2))
                c.clamp(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
                ctx.setFillColor(CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1))
                let x = px.minX + CGFloat(col) * cell, y = px.minY + CGFloat(row) * cell
                ctx.fill(CGRect(x: x / scale, y: y / scale, width: min(cell, px.maxX - x) / scale, height: min(cell, px.maxY - y) / scale))
            }
        }
    }

    private static func average(_ i: CGImage, _ r: CGRect) -> SIMD3<Double>? {
        guard !r.isNull, r.width >= 1, r.height >= 1, let crop = i.cropping(to: r) else { return nil }
        var p = [UInt8](repeating: 0, count: 4)
        guard let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        c.flush()
        guard p[3] > 127 else { return nil }
        return SIMD3(Double(p[0]), Double(p[1]), Double(p[2])) / Double(p[3])
    }
}

extension Renderer {
    private static func bitmap(_ w: Int, _ h: Int, like i: CGImage) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: i.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    /// A copy with its own pixels, so a small crop doesn't keep a whole screenshot in memory.
    public static func detached(_ i: CGImage) -> CGImage? {
        let c = bitmap(i.width, i.height, like: i)
        c?.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return c?.makeImage()
    }
    /// Adds a soft shadow on a transparent margin.
    public static func withShadow(_ i: CGImage, scale: CGFloat) -> CGImage? {
        let m = Int(40 * scale)
        guard let c = bitmap(i.width + m * 2, i.height + m * 2, like: i) else { return nil }
        c.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: CGColor(gray: 0, alpha: 0.45))
        c.draw(i, in: CGRect(x: m, y: m, width: i.width, height: i.height))
        return c.makeImage()
    }
}

extension Renderer {
    /// Squares off a window's see-through rounded corners using the window's own colour beside each corner.
    public static func flattened(_ i: CGImage) -> CGImage? {
        let w = i.width, h = i.height
        guard let c = bitmap(w, h, like: i) else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self), let space = c.colorSpace else { return nil }
        let row = c.bytesPerRow, reach = min(w, h) / 2
        var fills: [(CGRect, CGColor)] = []
        for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
            var found: [CGFloat] = [1, 1, 1, 1]
            for step in 0..<max(reach, 1) {
                let x = right ? w - 1 - step : step, y = bottom ? h - 1 - step : step   // Row 0 is the top.
                let p = data + y * row + x * 4
                if p[3] == 255 { found = [CGFloat(p[0]) / 255, CGFloat(p[1]) / 255, CGFloat(p[2]) / 255, 1]; break }
            }
            let area = CGRect(x: right ? w / 2 : 0, y: bottom ? 0 : h / 2, width: w - w / 2, height: h - h / 2)
            if let color = CGColor(colorSpace: space, components: found) { fills.append((area, color)) }
        }
        c.setBlendMode(.destinationOver)
        c.setShouldAntialias(false)
        for (area, color) in fills { c.setFillColor(color); c.fill(area) }
        return c.makeImage()
    }
}
