import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import GlintCore

let red = RGBA(1, 0.23, 0.19)

func canvas(_ w: Int, _ h: Int, _ paint: (CGContext) -> Void = { _ in }) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    paint(c)
    return c.makeImage()!
}
/// Pixel at x, y counted from the top left.
func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: 4)
    let one = i.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
    let c = CGContext(data: &out, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return out
}
func item(_ s: Annotation.Shape, id: Int = 1, width: CGFloat = 4) -> Annotation { Annotation(id: id, shape: s, color: red, width: width) }

@Test func renderKeepsPixelSizeAndOrientation() throws {
    let out = try #require(Renderer.render(base: canvas(200, 100), scale: 2, items: [item(.line(CGPoint(x: 10, y: 5), CGPoint(x: 90, y: 5)))]))
    #expect(out.width == 200 && out.height == 100)
    #expect(pixel(out, 100, 10)[1] < 100)
    #expect(pixel(out, 100, 90) == [255, 255, 255, 255])
}

@Test func baseImageIsNotFlipped() throws {
    let base = canvas(40, 40) { $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 30, width: 40, height: 10)) }
    let out = try #require(Renderer.render(base: base, scale: 1, items: [item(.step(1, CGPoint(x: 500, y: 500)))]))
    #expect(pixel(out, 20, 3)[0] == 0 && pixel(out, 20, 35)[0] == 255)
}

/// The covered area must come out identical whatever was under it, including see-through images.
@Test func blurKeepsNothingFromTheHiddenArea() throws {
    let area = CGRect(x: 50, y: 50, width: 100, height: 100)
    func blurred(alpha: CGFloat, _ secret: (CGContext) -> Void) throws -> CGImage {
        let base = canvas(200, 200) { c in
            c.clear(CGRect(x: 0, y: 0, width: 200, height: 200))
            c.setFillColor(CGColor(srgbRed: 0.8, green: 0.9, blue: 1, alpha: alpha)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); c.clip(to: area); secret(c)
        }
        return try #require(Renderer.render(base: base, scale: 1, items: [item(.blur(area))]))
    }
    for alpha in [1.0, 0.3] {
        let a = try blurred(alpha: alpha) { c in for x in stride(from: 50, to: 150, by: 4) { c.fill(CGRect(x: x, y: 50, width: 2, height: 100)) } }
        let b = try blurred(alpha: alpha) { $0.fill(CGRect(x: 60, y: 60, width: 50, height: 20)) }
        for y in stride(from: 50, to: 150, by: 3) { for x in stride(from: 50, to: 150, by: 3) {
            #expect(pixel(a, x, y) == pixel(b, x, y) && pixel(a, x, y)[3] == 255)
        } }
    }
}

@Test func blurLeavesTheRestAlone() throws {
    let base = canvas(200, 200) { $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 45, height: 200)) }
    let out = try #require(Renderer.render(base: base, scale: 1, items: [item(.blur(CGRect(x: 50, y: 50, width: 100, height: 100)))]))
    for (x, y) in [(10, 100), (49, 100), (150, 100), (100, 49), (100, 150)] { #expect(pixel(out, x, y) == pixel(base, x, y)) }
}

@Test func undoAndRedo() {
    var d = Drawing()
    let a = item(.box(CGRect(x: 0, y: 0, width: 10, height: 10)), id: d.nextID())
    d.add(a); d.replace(a.moved(by: CGVector(dx: 5, dy: 0))); d.remove(id: a.id)
    #expect(d.items.isEmpty)
    d.undo(); d.undo()
    #expect(d.items == [a])
    d.redo()
    #expect(d.items[0].bounds.minX > a.bounds.minX)
    d.undo(); d.add(item(.step(1, .zero), id: d.nextID()))
    #expect(!d.canRedo)
}

@Test func stepsCountUp() {
    var d = Drawing()
    #expect(d.nextStep == 1)
    d.add(item(.step(1, .zero), id: 1)); d.add(item(.step(2, .zero), id: 2))
    #expect(d.nextStep == 3)
    d.undo()
    #expect(d.nextStep == 2)
}

@Test func hitTesting() {
    let box = item(.box(CGRect(x: 10, y: 10, width: 100, height: 100)))
    #expect(box.contains(CGPoint(x: 10, y: 50)) && !box.contains(CGPoint(x: 60, y: 60)))
    let line = item(.line(.zero, CGPoint(x: 100, y: 100)))
    #expect(line.contains(CGPoint(x: 50, y: 52)) && !line.contains(CGPoint(x: 80, y: 20)))
    var d = Drawing()
    d.add(item(.step(1, CGPoint(x: 50, y: 50)), id: 1)); d.add(item(.step(2, CGPoint(x: 52, y: 50)), id: 2))
    #expect(d.topmost(at: CGPoint(x: 51, y: 50))?.id == 2)
}

@Test func windowPicking() {
    let w = [WindowInfo(id: 9, frame: CGRect(x: 0, y: 0, width: 1500, height: 30), layer: 25),
             WindowInfo(id: 1, frame: CGRect(x: 100, y: 100, width: 200, height: 200), layer: 0),
             WindowInfo(id: 2, frame: CGRect(x: 0, y: 0, width: 600, height: 600), layer: 0)]
    #expect(pickWindow(at: CGPoint(x: 150, y: 150), in: w)?.id == 1)
    #expect(pickWindow(at: CGPoint(x: 10, y: 10), in: w)?.id == 2)
    #expect(pickWindow(at: CGPoint(x: 900, y: 900), in: w) == nil)
}

@Test func resizeCanCrossOverAndStaysOnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 500, height: 500), r = CGRect(x: 100, y: 100, width: 100, height: 100)
    #expect(Handle.right.resize(r, to: CGPoint(x: 50, y: 0), within: screen) == CGRect(x: 50, y: 100, width: 50, height: 100))
    #expect(Handle.bottomRight.resize(r, to: CGPoint(x: 900, y: 900), within: screen) == CGRect(x: 100, y: 100, width: 400, height: 400))
}

@Test func toolbarAlwaysOnScreen() {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982), size = CGSize(width: 600, height: 44)
    for s in [CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 1490, y: 960, width: 20, height: 20), screen] {
        #expect(screen.contains(CGRect(origin: toolbarOrigin(size: size, selection: s, screen: screen), size: size)))
    }
}

/// Set GLINT_SAMPLE to a path to write a picture of every tool, for checking by eye.
@Test func sampleSheet() throws {
    guard let path = ProcessInfo.processInfo.environment["GLINT_SAMPLE"] else { return }
    let base = canvas(1400, 700) { c in
        c.setFillColor(CGColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1400, height: 350))
        c.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1))
        for x in stride(from: 900, to: 1300, by: 14) { c.fill(CGRect(x: x, y: 480, width: 7, height: 60)) }
    }
    let blue = RGBA(0, 0.48, 1), yellow = RGBA(1, 0.8, 0)
    let wave = (0..<60).map { CGPoint(x: 40 + Double($0) * 3, y: 280 + sin(Double($0) / 5) * 25) }
    let items = [
        item(.arrow(CGPoint(x: 30, y: 30), CGPoint(x: 200, y: 110))), item(.arrow(CGPoint(x: 220, y: 40), CGPoint(x: 250, y: 50)), width: 8),
        item(.line(CGPoint(x: 280, y: 30), CGPoint(x: 400, y: 110))),
        Annotation(id: 1, shape: .box(CGRect(x: 30, y: 140, width: 130, height: 80)), color: blue, width: 3),
        item(.circle(CGRect(x: 190, y: 140, width: 130, height: 80))), item(.pen(wave)),
        Annotation(id: 2, shape: .highlighter([CGPoint(x: 280, y: 280), CGPoint(x: 420, y: 280)]), color: yellow, width: 4),
        Annotation(id: 3, shape: .text("Click here\nthen save", CGPoint(x: 350, y: 140)), color: blue, width: 4),
        item(.step(1, CGPoint(x: 480, y: 40))), Annotation(id: 4, shape: .step(12, CGPoint(x: 520, y: 40)), color: yellow, width: 4),
        item(.blur(CGRect(x: 540, y: 70, width: 100, height: 50))),
    ]
    let out = try #require(Renderer.render(base: base, scale: 2, items: items))
    let d = try #require(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(d, out, nil)
    #expect(CGImageDestinationFinalize(d))
}

@Test func shadowAddsTransparentMarginAndKeepsTheShot() throws {
    let out = try #require(Renderer.withShadow(canvas(100, 60), scale: 1))
    #expect(out.width == 180 && out.height == 140)
    #expect(pixel(out, 90, 70) == [255, 255, 255, 255])
    #expect(pixel(out, 0, 0)[3] < 10)
    #expect(pixel(out, 90, 110)[3] > 40)
}

@Test func detachedCopyMatches() throws {
    let big = canvas(100, 100) { $0.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 90, width: 10, height: 10)) }
    let crop = try #require(big.cropping(to: CGRect(x: 0, y: 0, width: 20, height: 20)))
    let out = try #require(Renderer.detached(crop))
    #expect(out.width == 20 && out.height == 20)
    #expect(pixel(out, 5, 5) == [255, 0, 0, 255] && pixel(out, 15, 15) == [255, 255, 255, 255])
}

@Test func gripsResizeEveryKindOfDrawing() {
    let box = item(.box(CGRect(x: 10, y: 10, width: 100, height: 50)))
    #expect(box.dragged(.frame(.bottomRight), to: CGPoint(x: 210, y: 110)).shape == .box(CGRect(x: 10, y: 10, width: 200, height: 100)))
    #expect(item(.arrow(.zero, CGPoint(x: 50, y: 50))).dragged(.end, to: CGPoint(x: 90, y: 10)).shape == .arrow(.zero, CGPoint(x: 90, y: 10)))
    let pen = item(.pen([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 20)])).dragged(.frame(.bottomRight), to: CGPoint(x: 20, y: 40))
    #expect(pen.shape == .pen([CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 40)]))
    for s in [Annotation.Shape.text("Hello", CGPoint(x: 100, y: 100)), .step(1, CGPoint(x: 100, y: 100))] {
        for h in [Handle.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let a = item(s), b = a.bounds, anchor = h.opposite.point(in: b), from = h.point(in: b)
            let big = a.dragged(.frame(h), to: CGPoint(x: anchor.x + (from.x - anchor.x) * 2, y: anchor.y + (from.y - anchor.y) * 2))
            #expect(big.bounds.width > b.width * 1.8 && h.opposite.point(in: big.bounds).distance(to: anchor) < 1.5)
        }
    }
}

@Test func sliderDragIsOneUndoStep() {
    var d = Drawing()
    var a = item(.circle(CGRect(x: 0, y: 0, width: 50, height: 50)), id: d.nextID())
    d.add(a)
    for w in 5...10 { a.width = CGFloat(w); d.amend(a) }
    d.endAmend()
    #expect(d.items[0].width == 10)
    d.undo()
    #expect(d.items[0].width == 4)
}

@Test func flattenedWindowHasNoSeeThroughCorners() throws {
    let base = canvas(200, 120) { c in
        c.clear(CGRect(x: 0, y: 0, width: 200, height: 120))
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 200, height: 120), cornerWidth: 24, cornerHeight: 24, transform: nil)); c.clip()
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 80, width: 200, height: 40))
    }
    #expect(pixel(base, 0, 0)[3] == 0)
    let out = try #require(Renderer.flattened(base))
    #expect(out.width == 200 && out.height == 120)
    for x in [0, 3, 196, 199] {
        #expect(pixel(out, x, 0) == [255, 0, 0, 255] && pixel(out, x, 119) == [0, 0, 255, 255])
    }
    #expect(pixel(out, 100, 60) == pixel(base, 100, 60))
}
