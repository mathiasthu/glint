#if GLINT_CHECKS
import AppKit
import GlintCore

/// Command-line checks that need no clicking.
/// Never compiled into the installed app: with Screen Recording allowed, any program could use them to take screenshots.
///   --icons <dir>          write the app icon at every size
///   --snapshot <dir>       draw the settings window and toolbar to PNG files, off screen
///   --check-overlay <dir> -saveFolder <dir> -playSound NO
///                          drive the real overlay with made-up clicks on a fake screen, off screen
///   --check-capture <dir>  capture the screen and front window (needs Screen Recording)
@MainActor enum Checks {
    static func run(_ args: [String]) -> Bool {
        guard args.count >= 3 else { return false }
        let dir = URL(fileURLWithPath: args[2], isDirectory: true)
        func write(_ i: CGImage?, _ name: String, _ scale: CGFloat = 1) {
            if let i { try? Output.png(Shot(image: i, scale: scale))?.write(to: dir.appendingPathComponent(name)) }
        }
        switch args[1] {
        case "--icons":
            for s in [16, 32, 128, 256, 512] { write(Glyph.icon(s), "icon_\(s)x\(s).png"); write(Glyph.icon(s * 2), "icon_\(s)x\(s)@2x.png", 2) }
            exit(0)
        case "--snapshot":
            for dark in [false, true] {
                let look = NSAppearance(named: dark ? .darkAqua : .aqua), tag = dark ? "dark" : "light"
                let w = SettingsWindow.contentForSnapshot()
                w.appearance = look
                let bar = ToolbarView()
                let host = NSWindow(contentRect: bar.frame, styleMask: .borderless, backing: .buffered, defer: true)
                host.appearance = look; host.contentView = bar
                // One picture per active tool, used for the demo video.
                bar.show(canUndo: true, canRedo: false)
                for t in ToolbarView.tools {
                    bar.show(tool: t.tool); bar.layoutSubtreeIfNeeded()
                    if let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) { bar.cacheDisplay(in: bar.bounds, to: rep); write(rep.cgImage, "bar-\(tag)-\(t.tool.rawValue).png", 2) }
                }
                bar.show(tool: .select); bar.show(canUndo: false, canRedo: false)
                for (window, name) in [(w, "settings"), (host, "toolbar")] {
                    guard let v = window.contentView?.superview ?? window.contentView else { continue }
                    v.layoutSubtreeIfNeeded()
                    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    write(rep.cgImage, "\(name)-\(tag).png", 2)
                }
            }
            exit(0)
        case "--check-overlay":
            Task { await overlay(dir); exit(0) }
            return true
        case "--check-capture":
            Task {
                var log = "permission: \(CGPreflightScreenCaptureAccess())\n"
                do {
                    let id = CGMainDisplayID(), shots = try await Capture.screens([id])
                    if let s = shots[id] { log += "screen: \(s.image.width)x\(s.image.height) at \(s.scale)x\n"; write(s.image, "screen.png", s.scale) }
                    if let w = Capture.windows().first(where: { $0.layer == 0 && $0.frame.width >= 40 && $0.frame.height >= 40 }) {
                        let s = try await Capture.window(w.id)
                        log += "window: \(s.image.width)x\(s.image.height) at \(s.scale)x, frame \(w.frame)\n"
                        write(s.image, "window.png", s.scale)
                        write(Renderer.withShadow(s.image, scale: s.scale), "window-shadow.png", s.scale)
                    }
                } catch { log += "error: \(error)\n" }
                try? log.write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            return true
        default: return false
        }
    }

    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    private static func fakeScreen() -> CGImage {
        let c = CGContext(data: nil, width: 3024, height: 1964, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<20 { for x in 0..<30 {
            c.setFillColor(CGColor(srgbRed: 0.55 + CGFloat(x) / 80, green: 0.6 + CGFloat(y) / 70, blue: 0.85, alpha: 1))
            c.fill(CGRect(x: x * 101, y: y * 99, width: 97, height: 95))
        } }
        return c.makeImage()!
    }

    private static func overlay(_ dir: URL) async {
        var log = "", failures = 0
        func note(_ s: String) { log += s + "\n" }
        func expect(_ ok: Bool, _ s: String) { note((ok ? "ok    " : "FAIL  ") + s); if !ok { failures += 1 } }
        func pngs() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: Prefs.saveFolder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("Glint ") }
        }
        note(String(format: "idle before: %.1f MB", footprintMB()))
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        for round in 1...6 {
            let before = Set(pngs())
            autoreleasepool {
                let session = Session()
                let view = OverlayView(frame: screen, shot: Shot(image: fakeScreen(), scale: 2),
                                       windows: [WindowInfo(id: 4_000_000_000, frame: CGRect(x: 100, y: 100, width: 400, height: 300), layer: 0)], session: session)
                let panel = NSPanel(contentRect: CGRect(x: -20000, y: -20000, width: 1512, height: 982), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.contentView = view
                var target: NSView?
                func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) {
                    let p = CGPoint(x: x, y: 982 - y)
                    guard let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
                    switch t {
                    case .leftMouseDown: target = view.hitTest(p); target?.mouseDown(with: e)
                    case .leftMouseDragged: target?.mouseDragged(with: e)
                    default: target?.mouseUp(with: e)
                    }
                }
                func drag(_ a: CGPoint, _ b: CGPoint) {
                    mouse(.leftMouseDown, a.x, a.y)
                    for i in 1...4 { let t = CGFloat(i) / 4; mouse(.leftMouseDragged, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t) }
                    mouse(.leftMouseUp, b.x, b.y)
                }
                func click(_ x: CGFloat, _ y: CGFloat) { mouse(.leftMouseDown, x, y); mouse(.leftMouseUp, x, y) }
                func key(_ s: String, _ code: UInt16 = 0, _ f: NSEvent.ModifierFlags = []) {
                    guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                   characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) else { return }
                    if f.contains(.command) { _ = view.performKeyEquivalent(with: e) } else { view.keyDown(with: e) }
                }
                func find<T: NSView>(_ t: T.Type) -> T? { view.subviews.lazy.compactMap { $0 as? T }.first }

                if round % 2 == 1 { drag(CGPoint(x: 300, y: 200), CGPoint(x: 900, y: 600)) } else { click(1200, 800) }
                guard let canvas = find(CanvasView.self) else { return expect(false, "canvas appeared") }
                let full = round % 2 == 0
                if round <= 2 { expect(canvas.frame == (full ? screen : CGRect(x: 300, y: 200, width: 600, height: 400)), "round \(round) selection \(canvas.frame)") }
                key("a"); drag(CGPoint(x: 350, y: 250), CGPoint(x: 500, y: 350))
                key("b"); drag(CGPoint(x: 520, y: 260), CGPoint(x: 700, y: 360))
                key("h"); drag(CGPoint(x: 350, y: 450), CGPoint(x: 560, y: 450))
                key("x"); drag(CGPoint(x: 650, y: 420), CGPoint(x: 800, y: 520))
                key("n"); click(400, 400); click(440, 400)
                key("o"); drag(CGPoint(x: 720, y: 250), CGPoint(x: 820, y: 330))
                if round <= 2 { expect(canvas.drawing.items.count == 7, "drew 7 items, got \(canvas.drawing.items.count)") }
                key("z", 0, .command)
                if round <= 2 { expect(canvas.drawing.items.count == 6, "undo leaves 6") }
                key("v"); drag(CGPoint(x: 400, y: 400), CGPoint(x: 420, y: 430))
                if round <= 2 {
                    let moved = canvas.drawing.items.contains { if case .step(1, let c) = $0.shape { return abs(c.x + canvas.frame.minX - 420) < 1 && abs(c.y + canvas.frame.minY - 430) < 1 }; return false }
                    expect(moved, "select tool moved step 1")
                }
                if round == 1 {
                    let arrow = canvas.drawing.items[0].bounds.offsetBy(dx: canvas.frame.minX, dy: canvas.frame.minY)
                    drag(CGPoint(x: 300, y: 400), CGPoint(x: 250, y: 400))
                    expect(canvas.frame == CGRect(x: 250, y: 200, width: 650, height: 400), "left handle resized to \(canvas.frame)")
                    let after = canvas.drawing.items[0].bounds.offsetBy(dx: canvas.frame.minX, dy: canvas.frame.minY)
                    expect(abs(arrow.minX - after.minX) < 0.01, "drawing stayed in place after resize")
                    key("v"); drag(CGPoint(x: 520, y: 300), CGPoint(x: 520, y: 300)); key("\u{7F}", 51)
                    expect(canvas.drawing.items.count == 5, "delete key removed the box")
                    key("z", 0, .command)
                }
                if round <= 2 {
                    let n = canvas.drawing.items.count
                    key("t"); click(600, 480)
                    canvas.insertText("Click herre", replacementRange: NSRange(location: NSNotFound, length: 0))
                    for s in [#selector(NSResponder.moveLeft(_:)), #selector(NSResponder.deleteBackward(_:))] { canvas.doCommand(by: s) }
                    key("v")
                    var typed = false
                    if case .text("Click here", _)? = canvas.drawing.items.last?.shape { typed = true }
                    expect(typed && canvas.drawing.items.count == n + 1 && !canvas.isEditingText, "text tool added text")
                }
                if round <= 2 {
                    key("o"); drag(CGPoint(x: 700, y: 480), CGPoint(x: 780, y: 540))
                    func circle() -> CGRect { if case .circle(let r)? = canvas.selected?.shape { return r.offsetBy(dx: canvas.frame.minX, dy: canvas.frame.minY) }; return .null }
                    expect(circle() == CGRect(x: 700, y: 480, width: 80, height: 60), "new circle is selected")
                    canvas.setStyle(width: 6, done: false); canvas.setStyle(width: 9)
                    expect(canvas.selected?.width == 9, "slider changes the last drawing")
                    drag(CGPoint(x: 780, y: 540), CGPoint(x: 840, y: 570))
                    expect(circle() == CGRect(x: 700, y: 480, width: 140, height: 90), "corner grip resizes while the circle tool is on")
                    drag(CGPoint(x: 720.5, y: 493.2), CGPoint(x: 700.5, y: 483.2))
                    expect(circle() == CGRect(x: 680, y: 470, width: 140, height: 90), "dragging its edge moves it: \(circle())")
                    let n = canvas.drawing.items.count
                    key("d", 2, .command)
                    expect(canvas.drawing.items.count == n + 1, "duplicate")
                    key("", 124); key("", 124)
                    expect(circle().minX == 696, "arrow keys nudge")
                    for _ in 0..<2 { key("z", 0, .command) }
                    expect(canvas.drawing.items.count == n, "nudges and duplicate each undo in one step")
                    key("v"); drag(CGPoint(x: 750, y: 470), CGPoint(x: 750, y: 470))
                }
                view.layoutSubtreeIfNeeded()
                if round <= 2, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let i = rep.cgImage, let d = Output.png(Shot(image: i, scale: 2)) { try? d.write(to: dir.appendingPathComponent("overlay-\(round).png")) }
                }
                if round == 6 { note(String(format: "while editing a full screen: %.1f MB", footprintMB())) }
                key("s", 1, .command)
                panel.contentView = nil; panel.close()
            }
            try? await Task.sleep(for: .seconds(1.5))
            let new = Set(pngs()).subtracting(before)
            let image = new.first.flatMap { NSBitmapImageRep(data: (try? Data(contentsOf: $0)) ?? Data()) }
            let want = round % 2 == 0 ? (3024, 1964) : round == 1 ? (1300, 800) : (1200, 800)
            if round <= 2 { expect(image?.pixelsWide == want.0 && image?.pixelsHigh == want.1, "saved \(image?.pixelsWide ?? 0)x\(image?.pixelsHigh ?? 0)") }
            note(String(format: "idle after round %d: %.1f MB", round, footprintMB()))
        }
        // A made-up rounded window through all three formats.
        if let c = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 400, height: 300), cornerWidth: 32, cornerHeight: 32, transform: nil))
            c.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)); c.fillPath()
            let shot = Shot(image: c.makeImage()!, scale: 2, isWindow: true)
            func corner(_ d: Data?) -> (Int, CGFloat) {
                guard let d, let r = NSBitmapImageRep(data: d) else { return (0, -1) }
                return (r.pixelsWide, r.hasAlpha ? r.colorAt(x: 0, y: 0)?.alphaComponent ?? -1 : 1)
            }
            expect(corner(Output.png(Output.prepare(shot, as: .transparent, shadow: true))) == (560, 0), "transparent PNG has a clear margin")
            expect(corner(Output.png(Output.prepare(shot, as: .transparent, shadow: false))) == (400, 0), "without shadow only the corners are clear")
            expect(corner(Output.png(Output.prepare(shot, as: .plain, shadow: true))) == (400, 1), "screenshot-only PNG is exact size and solid")
            let j = Output.jpg(Output.prepare(shot, as: .jpg, shadow: true))
            expect(corner(j) == (400, 1) && j?.prefix(2) == Data([0xFF, 0xD8]), "JPG is exact size and solid")
        }
        expect(pngs().allSatisfy { $0.pathExtension == Prefs.saveFormat.fileExtension }, "files end in .\(Prefs.saveFormat.fileExtension)")
        note("failures: \(failures)")
        try? log.write(to: dir.appendingPathComponent("overlay-log.txt"), atomically: true, encoding: .utf8)
    }
}
#endif
