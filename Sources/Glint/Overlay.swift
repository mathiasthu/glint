import AppKit
import Carbon.HIToolbox
import GlintCore

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Draws with y pointing up and ignores the mouse.
private class PassiveView: NSView {
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height) }
}

private final class FrozenView: PassiveView {
    let image: CGImage
    init(frame: CGRect, image: CGImage) { self.image = image; super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.contents = image; layer?.contentsGravity = .resize }
}

/// Darkens everything outside the highlighted area. Four plain rectangles, so moving it costs almost nothing.
private final class DimView: PassiveView {
    private let sides = (0..<4).map { _ in CALayer() }, border = CALayer()
    private var shown: (hole: CGRect?, outlined: Bool)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        for s in sides { s.backgroundColor = CGColor(gray: 0, alpha: 0.58); layer?.addSublayer(s) }
        border.borderWidth = 2
        border.borderColor = NSColor.controlAccentColor.cgColor
        layer?.addSublayer(border)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(hole: CGRect?, outlined: Bool = true) {
        if let shown, shown.hole == hole, shown.outlined == outlined { return }
        shown = (hole, outlined)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let b = bounds, h = hole.map { up($0).intersection(b) } ?? CGRect(x: 0, y: 0, width: 0, height: 0)
        sides[0].frame = CGRect(x: 0, y: h.maxY, width: b.width, height: b.height - h.maxY)
        sides[1].frame = CGRect(x: 0, y: 0, width: b.width, height: h.minY)
        sides[2].frame = CGRect(x: 0, y: h.minY, width: h.minX, height: h.height)
        sides[3].frame = CGRect(x: h.maxX, y: h.minY, width: b.width - h.maxX, height: h.height)
        border.isHidden = hole == nil || !outlined
        if let hole { border.frame = up(hole).insetBy(dx: -2, dy: -2).intersection(b) }
        CATransaction.commit()
    }
}

private final class HandlesView: PassiveView {
    private let dots = CAShapeLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        dots.fillColor = .white; dots.lineWidth = 1.5; dots.strokeColor = NSColor.controlAccentColor.cgColor
        layer?.addSublayer(dots)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ r: CGRect?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let p = CGMutablePath()
        if let r { for h in Handle.allCases { let c = h.point(in: up(r)); p.addEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)) } }
        dots.path = p
        CATransaction.commit()
    }
}

/// One per screen. Picks what to capture, then hosts the drawing canvas.
final class OverlayView: NSView {
    private enum Phase { case picking, dragging, loading, editing, locked }
    private enum Kind { case window, screen, area }

    private let frozen: Shot
    private let windows: [WindowInfo]   // In this view's coordinates.
    private weak var session: Session?
    private let dim: DimView, handles: HandlesView
    private let sizeTag = TagView(), tip = TagView()
    private var windowImage: FrozenView?
    private var canvas: CanvasView?
    private var toolbar: ToolbarView?
    private var phase = Phase.picking
    private var kind = Kind.area
    private var selection = CGRect.zero
    private var start = CGPoint.zero
    private var handle: Handle?

    init(frame: CGRect, shot: Shot, windows: [WindowInfo], session: Session) {
        frozen = shot; self.windows = windows; self.session = session
        dim = DimView(frame: frame); handles = HandlesView(frame: frame)
        super.init(frame: frame)
        addSubview(FrozenView(frame: frame, image: shot.image))
        addSubview(dim); addSubview(handles)
        addSubview(sizeTag)
        dim.show(hole: nil)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if phase == .picking || phase == .dragging { addCursorRect(bounds, cursor: .crosshair) } }

    /// Lets the resize handles win over the canvas they sit on.
    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = superview.map { convert(p, from: $0) } ?? p
        if phase == .editing, kind == .area, toolbar?.frame.contains(q) != true, Handle.hit(q, in: selection) != nil { return self }
        return super.hitTest(p)
    }

    // MARK: Picking

    func hover(_ p: CGPoint) {
        guard phase == .picking else { return }
        dim.show(hole: pickWindow(at: p, in: windows)?.frame ?? bounds)
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        hover(p)
        guard phase == .editing, let canvas else { return }
        let want: NSCursor
        if toolbar?.frame.contains(p) == true { want = .arrow }
        else if kind == .area, Handle.hit(p, in: selection) != nil { want = .pointingHand }
        else if canvas.frame.contains(p) { want = canvas.cursor(at: canvas.convert(p, from: self), command: e.modifierFlags.contains(.command)) }
        else { want = .arrow }
        if NSCursor.current != want { want.set() }
    }
    override func mouseEntered(with e: NSEvent) { if phase == .picking { window?.makeKey() } }
    override func mouseExited(with e: NSEvent) { if phase == .picking { dim.show(hole: nil) } }

    override func mouseDown(with e: NSEvent) {
        start = convert(e.locationInWindow, from: nil)
        guard phase == .editing, kind == .area else { return }
        canvas?.commitText()
        handle = Handle.hit(start, in: selection)
        if handle != nil { toolbar?.isHidden = true }
        else if canvas?.drawing.items.isEmpty == true { reset(); phase = .picking }
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let h = handle {
            let r = h.resize(selection, to: p, within: bounds).pixelAligned(scale: frozen.scale)
            if r.width >= 4, r.height >= 4, let crop = crop(r) {
                // Dragging past the far edge swaps which handle is being held.
                handle = Handle.allCases.min { $0.point(in: r).distance(to: p) < $1.point(in: r).distance(to: p) }
                selection = r; canvas?.reframe(r, base: crop); showSelection()
            }
            return
        }
        guard phase == .picking || phase == .dragging else { return }
        if phase == .picking, p.distance(to: start) < 4 { return }
        phase = .dragging
        selection = CGRect(start, p).intersection(bounds).pixelAligned(scale: frozen.scale)
        dim.show(hole: selection)
        showSize()
    }

    override func mouseUp(with e: NSEvent) {
        if handle != nil { handle = nil; toolbar?.isHidden = false; placeToolbar(); return }
        switch phase {
        case .dragging:
            guard selection.width >= 4, selection.height >= 4, let image = crop(selection) else { reset(); phase = .picking; return }
            edit(.area, selection, Shot(image: image, scale: frozen.scale))
        case .picking:
            guard let w = pickWindow(at: start, in: windows) else { return edit(.screen, bounds, frozen) }
            phase = .loading
            session?.lockOthers(except: self)
            Task { [weak self] in
                let shot = try? await Capture.window(w.id)
                guard let self, self.phase == .loading else { return }
                if let shot { self.edit(.window, w.frame, shot); return }
                // The window closed since the screen froze, so use what was visible.
                let r = w.frame.intersection(self.bounds).pixelAligned(scale: self.frozen.scale)
                if let image = self.crop(r) { self.edit(.area, r, Shot(image: image, scale: self.frozen.scale)) } else { self.session?.end() }
            }
        default: break
        }
    }

    private func crop(_ r: CGRect) -> CGImage? {
        let s = frozen.scale
        return frozen.image.cropping(to: CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s))
    }
    private func reset() {
        canvas?.removeFromSuperview(); canvas = nil
        toolbar?.removeFromSuperview(); toolbar = nil
        windowImage?.removeFromSuperview(); windowImage = nil
        sizeTag.isHidden = true; tip.isHidden = true
        handles.show(nil); dim.show(hole: nil)
        window?.invalidateCursorRects(for: self)
    }
    func lock() { phase = .locked; reset() }

    // MARK: Editing

    private func edit(_ k: Kind, _ r: CGRect, _ shot: Shot) {
        session?.lockOthers(except: self)
        kind = k; selection = r; phase = .editing
        // A window keeps its on-screen size even if its image came back a pixel different.
        let c = CanvasView(frame: r, base: shot.image, scale: k == .window ? CGFloat(shot.image.width) / r.width : shot.scale)
        let t = ToolbarView()
        c.onChange = { [weak c, weak t] in if let d = c?.drawing { t?.show(canUndo: d.canUndo, canRedo: d.canRedo) } }
        c.onFinish = { [weak self] in self?.perform(.copy) }
        t.onTool = { [weak self] in self?.use($0) }
        t.onColor = { [weak c] in c?.setStyle(color: $0) }
        t.onWidth = { [weak c] in c?.setStyle(width: $0, done: $1) }
        t.onTip = { [weak self] in self?.showTip($0) }
        c.onSelect = { [weak t] in t?.show(selected: $0) }
        t.onAction = { [weak self] in self?.perform($0) }
        t.onFormats = { [weak self] in self?.showFormats($0, $1) }
        if k == .window {
            let image = FrozenView(frame: r, image: shot.image)
            addSubview(image, positioned: .below, relativeTo: handles)
            windowImage = image
        }
        addSubview(c, positioned: .below, relativeTo: handles)
        addSubview(t)
        addSubview(tip)
        canvas = c; toolbar = t
        showSelection(); placeToolbar()
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(self)
    }
    private func showSelection() {
        // A window's own image sits on the dimmed screen, so its rounded corners stay clean.
        dim.show(hole: kind == .window ? nil : selection)
        handles.show(kind == .area ? selection : nil)
        if kind == .area { showSize() } else { sizeTag.isHidden = true }
    }
    private func showSize() {
        let s = frozen.scale
        sizeTag.text = "\(Int(selection.width * s)) × \(Int(selection.height * s))"
        let y = selection.minY - sizeTag.frame.height - 8
        sizeTag.setFrameOrigin(CGPoint(x: max(4, min(selection.minX, bounds.maxX - sizeTag.frame.width - 4)), y: y < 4 ? selection.minY + 8 : y))
        sizeTag.isHidden = false
    }
    private func showTip(_ t: (String, CGFloat)?) {
        guard let t, let bar = toolbar else { tip.isHidden = true; return }
        tip.text = t.0
        let below = bar.frame.maxY + 7, size = tip.frame.size
        tip.setFrameOrigin(CGPoint(x: min(max(4, bar.frame.minX + t.1 - size.width / 2), bounds.maxX - size.width - 4),
                                   y: below + size.height < bounds.maxY ? below : bar.frame.minY - size.height - 7))
        tip.isHidden = false
    }
    private func placeToolbar() {
        guard let t = toolbar else { return }
        t.setFrameOrigin(toolbarOrigin(size: t.frame.size, selection: selection.intersection(bounds), screen: bounds))
    }
    /// Picking a format remembers it and finishes the capture with it.
    private func showFormats(_ a: ToolbarView.Action, _ button: NSView) {
        guard let window else { return }
        canvas?.commitText()
        tip.isHidden = true
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: a == .copy ? "Copy As" : "Save As"))
        for i in formatItems(copy: a == .copy, then: { [weak self] in self?.perform(a) }) { menu.addItem(i) }
        // The two arrows look alike, so the Copy one can save as well.
        if a == .copy {
            menu.addItem(.separator())
            let folder = FileManager.default.displayName(atPath: Prefs.saveFolder.path)
            menu.addItem(ActionItem("Save to \(folder)", on: false) { [weak self] in self?.perform(.save) })
        }
        // Menus open below the overlay's usual level.
        let level = window.level
        window.level = NSWindow.Level(NSWindow.Level.popUpMenu.rawValue - 1)
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 6 : -6), in: button)
        window.level = level
    }
    private func use(_ tool: Tool) { canvas?.tool = tool; toolbar?.show(tool: tool) }

    func perform(_ a: ToolbarView.Action) {
        guard phase == .editing, let canvas else { return }
        switch a {
        case .undo: canvas.undo()
        case .redo: canvas.redo()
        case .duplicate: canvas.duplicateSelection()
        case .delete: canvas.deleteSelection()
        case .cancel: session?.end()
        case .copy, .save, .pin:
            guard let drawn = canvas.result() else { return Output.fail("The screenshot couldn't be drawn.") }
            let shot = Shot(image: drawn.image, scale: drawn.scale, isWindow: kind == .window)
            switch a {
            case .pin:
                let origin = window?.convertPoint(toScreen: convert(CGPoint(x: selection.minX, y: selection.maxY), to: nil)) ?? .zero
                Pin.show(Shot(image: Renderer.detached(shot.image) ?? shot.image, scale: shot.scale, isWindow: shot.isWindow), at: origin)
            case .copy: Output.copy(shot)
            default: Output.save(shot)
            }
            session?.end()
        }
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        switch Int(e.keyCode) {
        case kVK_Escape:
            if canvas?.selected != nil { canvas?.deselect() } else { session?.end() }
        case kVK_Return, kVK_ANSI_KeypadEnter: perform(.copy)
        case kVK_Delete, kVK_ForwardDelete: canvas?.deleteSelection()
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            let d: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1, k = Int(e.keyCode)
            canvas?.nudge(k == kVK_LeftArrow ? -d : k == kVK_RightArrow ? d : 0, k == kVK_UpArrow ? -d : k == kVK_DownArrow ? d : 0)
        default:
            guard phase == .editing, e.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  let t = ToolbarView.tools.first(where: { $0.key == e.charactersIgnoringModifiers?.lowercased() }) else { return }
            use(t.tool)
        }
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.contains(.command), let key = e.charactersIgnoringModifiers?.lowercased() else { return false }
        if canvas?.isEditingText == true, key == "v" { canvas?.paste(); return true }
        switch key {
        case "s": perform(.save)
        case "c": perform(.copy)
        case "d": perform(.duplicate)
        case "z": perform(e.modifierFlags.contains(.shift) ? .redo : .undo)
        default: return false
        }
        return true
    }
}

/// One capture, from the shortcut to copy, save or cancel. Everything it holds is released at the end.
@MainActor final class Session {
    private static var current: Session?
    private var panels: [NSPanel] = []
    private var ended = false

    static func begin() {
        // A second press cancels, so there is always a way out even if the overlay has no keyboard focus.
        if let current { return current.end() }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            SettingsWindow.show()
            return
        }
        let s = Session()
        current = s
        Task { await s.start() }
    }

    private func start() async {
        let windows = Capture.windows()
        let screens: [(NSScreen, CGDirectDisplayID)] = NSScreen.screens.compactMap { s in
            (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { (s, $0) }
        }
        let shots: [CGDirectDisplayID: Shot]
        do { shots = try await Capture.screens(screens.map(\.1)) } catch {
            end()
            return Output.fail("Glint couldn't capture the screen.", error.localizedDescription)
        }
        guard !ended else { return }
        let mouse = NSEvent.mouseLocation
        for (screen, id) in screens {
            guard let shot = shots[id] else { continue }
            let origin = CGDisplayBounds(id).origin, size = screen.frame.size
            let local = windows.map { WindowInfo(id: $0.id, frame: $0.frame.offsetBy(dx: -origin.x, dy: -origin.y), layer: $0.layer) }
            let view = OverlayView(frame: CGRect(origin: .zero, size: size), shot: shot, windows: local, session: self)
            let p = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.hasShadow = false
            p.animationBehavior = .none; p.acceptsMouseMovedEvents = true
            p.contentView = view
            p.setFrame(screen.frame, display: true)
            p.orderFrontRegardless()
            panels.append(p)
            if screen.frame.contains(mouse) {
                p.makeKey(); p.makeFirstResponder(view)
                view.hover(CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y))
            }
        }
        if panels.isEmpty { end() }
    }

    func lockOthers(except v: OverlayView) {
        for p in panels where p.contentView !== v { (p.contentView as? OverlayView)?.lock() }
    }

    func end() {
        guard !ended else { return }
        ended = true
        for p in panels { p.orderOut(nil); p.contentView = nil; p.close() }
        panels.removeAll()
        Session.current = nil
        NSCursor.arrow.set()
        trimMemory()
    }
}
