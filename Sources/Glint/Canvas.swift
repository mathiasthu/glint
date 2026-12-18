import AppKit
import GlintCore

/// A clear layer holding only the drawings. The screenshot sits in its own layer below and is never repainted.
final class CanvasView: NSView, @preconcurrency NSTextInputClient {
    private enum Grab { case none, create, move(Annotation), grip(Annotation, Grip) }
    private struct Editing { var item: Annotation; var text: [Character]; var caret: Int; var marked = "" }

    private(set) var base: CGImage
    private(set) var scale: CGFloat
    private(set) var drawing = Drawing()
    var tool: Tool = .select { didSet { commitText(); if tool != .select { selectedID = nil } } }
    private var color = Prefs.palette[Prefs.colorIndex].color
    private var lineWidth = Prefs.lineWidth
    private var selectedID: Int? { didSet { if oldValue != selectedID { needsDisplay = true; onSelect(selected) } } }
    private var live: Annotation?
    private var grab = Grab.none
    private var start = CGPoint.zero
    private var editing: Editing?
    var onChange: () -> Void = {}
    var onSelect: (Annotation?) -> Void = { _ in }
    var onFinish: () -> Void = {}

    init(frame: CGRect, base: CGImage, scale: CGFloat) {
        self.base = base; self.scale = scale
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var isEditingText: Bool { editing != nil }
    var selected: Annotation? { drawing.items.first { $0.id == selectedID } }

    func reframe(_ r: CGRect, base: CGImage) {
        drawing.shiftAll(by: CGVector(dx: frame.minX - r.minX, dy: frame.minY - r.minY))
        self.base = base
        frame = r
        needsDisplay = true
    }

    func result() -> Shot? {
        commitText()
        return Renderer.render(base: base, scale: scale, items: drawing.items).map { Shot(image: $0, scale: scale) }
    }

    // MARK: Drawing

    private var visible: [Annotation] {
        var items = drawing.items
        for l in [live, editing.map(display)].compactMap({ $0 }) {
            if let i = items.firstIndex(where: { $0.id == l.id }) { items[i] = l } else { items.append(l) }
        }
        return items
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let items = visible
        Renderer.draw(items, base: base, scale: scale, overlay: true, in: ctx)
        if let e = editing { drawEditing(e, ctx); return }
        guard let a = items.first(where: { $0.id == selectedID }) else { return }
        let accent = NSColor.controlAccentColor.cgColor
        ctx.setStrokeColor(accent)
        switch a.shape {
        case .arrow, .line: break
        default:
            ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(a.gripFrame)
            ctx.setLineDash(phase: 0, lengths: [])
        }
        ctx.setFillColor(.white); ctx.setLineWidth(1.5)
        for g in a.grips { ctx.addEllipse(in: CGRect(x: g.point.x - 4.5, y: g.point.y - 4.5, width: 9, height: 9)); ctx.drawPath(using: .fillStroke) }
    }

    private func refresh(_ rects: CGRect?...) {
        for case let r? in rects where !r.isNull { setNeedsDisplay(r.insetBy(dx: -12, dy: -12)) }
    }
    private func setLive(_ a: Annotation?) { refresh(live?.bounds, a?.bounds); live = a }
    private func changed() { needsDisplay = true; onChange(); onSelect(selected) }

    // MARK: Style and edits

    /// Changes the selected drawing, which is the last one placed unless another was picked.
    func setStyle(color c: RGBA? = nil, width w: CGFloat? = nil, done: Bool = true) {
        if let c { color = c }
        if let w { lineWidth = w }
        if var e = editing {
            if let c { e.item.color = c }
            if let w { e.item.width = w }
            refresh(display(editing!).bounds, display(e).bounds)
            editing = e
        } else if var a = selected {
            let before = a.bounds
            if let c { a.color = c }
            if let w { a.width = w }
            drawing.amend(a)
            refresh(before, a.bounds)
            onChange()
        }
        if done { drawing.endAmend() }
    }
    func undo() { commitText(); drawing.undo(); if selected == nil { selectedID = nil }; changed() }
    func redo() { commitText(); drawing.redo(); if selected == nil { selectedID = nil }; changed() }
    func deleteSelection() {
        guard let id = selectedID else { return }
        drawing.remove(id: id); selectedID = nil; changed()
    }
    func duplicateSelection() {
        guard let a = selected else { return }
        let d = a.duplicated(id: drawing.nextID())
        drawing.add(d); selectedID = d.id; changed()
    }
    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let a = selected else { return }
        drawing.amend(a.moved(by: CGVector(dx: dx, dy: dy))); changed()
    }
    func deselect() { selectedID = nil }

    // MARK: Mouse

    /// What a press at `p` would pick up. Drawing tools only pick up the selected item, so new ones can start anywhere else.
    private func grabbable(at p: CGPoint, any: Bool) -> Annotation? {
        if tool == .select || any {
            if let s = selected, s.contains(p) || s.gripFrame.contains(p) { return s }
            return drawing.topmost(at: p) ?? drawing.items.last { $0.gripFrame.contains(p) }
        }
        if let hit = drawing.topmost(at: p), (tool == .step && hit.isStep) || (tool == .text && hit.isText) || (tool == .blur && hit.isBlur) { return hit }
        if let s = selected, !s.isBlur, s.contains(p, slop: 3) { return s }
        return nil
    }

    func cursor(at p: CGPoint, command: Bool) -> NSCursor {
        if editing != nil { return .arrow }
        if selected?.grip(at: p) != nil { return .pointingHand }
        if grabbable(at: p, any: command) != nil { return .openHand }
        return tool == .select ? .arrow : .crosshair
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        start = p; grab = .none
        if isEditingText { commitText(); return }
        if e.clickCount == 2 {
            if let a = drawing.topmost(at: p) { if a.isText { beginText(at: p, existing: a) }; return }
            if tool != .text, tool != .step { onFinish(); return }
        }
        if let s = selected, let g = s.grip(at: p) { grab = .grip(s, g); return }
        if let a = grabbable(at: p, any: e.modifierFlags.contains(.command)) {
            selectedID = a.id; grab = .move(a); NSCursor.closedHand.set(); return
        }
        selectedID = nil
        func new(_ s: Annotation.Shape) -> Annotation { Annotation(id: drawing.nextID(), shape: s, color: color, width: lineWidth) }
        switch tool {
        case .select: return
        case .arrow: live = new(.arrow(p, p))
        case .line: live = new(.line(p, p))
        case .box: live = new(.box(CGRect(p, p)))
        case .circle: live = new(.circle(CGRect(p, p)))
        case .blur: live = new(.blur(CGRect(p, p)))
        case .pen: setLive(new(.pen([p])))
        case .highlighter: setLive(new(.highlighter([p])))
        case .text: beginText(at: p, existing: nil); return
        case .step:
            let a = new(.step(drawing.nextStep, p))
            drawing.add(a); selectedID = a.id; grab = .move(a); changed(); return
        }
        grab = .create
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), shift = e.modifierFlags.contains(.shift)
        switch grab {
        case .none: return
        case .move(let a): setLive(a.moved(by: CGVector(dx: p.x - start.x, dy: p.y - start.y)))
        case .grip(let a, let g): setLive(a.dragged(g, to: p))
        case .create:
            guard var a = live else { return }
            switch a.shape {
            case .arrow: a.shape = .arrow(start, shift ? snapped(p) : p)
            case .line: a.shape = .line(start, shift ? snapped(p) : p)
            case .box: a.shape = .box(CGRect(start, shift ? squared(p) : p))
            case .circle: a.shape = .circle(CGRect(start, shift ? squared(p) : p))
            case .blur: a.shape = .blur(CGRect(start, p))
            case .pen(let pts): a.shape = .pen(pts + [p])
            case .highlighter(let pts): a.shape = .highlighter(shift ? [start, CGPoint(x: p.x, y: start.y)] : pts + [p])
            default: return
            }
            setLive(a)
        }
    }

    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), a = live, g = grab
        setLive(nil); grab = .none
        cursor(at: p, command: false).set()
        guard let a else { return }
        switch g {
        case .none: return
        case .move, .grip: drawing.replace(a)
        case .create:
            guard p.distance(to: start) >= 3 || isStroke(a) else { return }
            drawing.add(a)
            selectedID = a.id   // So the slider, colours and grips act on it straight away.
        }
        changed()
    }

    private func isStroke(_ a: Annotation) -> Bool {
        switch a.shape { case .pen(let p), .highlighter(let p): p.count > 2; default: false }
    }
    private func snapped(_ p: CGPoint) -> CGPoint {
        let step = CGFloat.pi / 4, angle = (atan2(p.y - start.y, p.x - start.x) / step).rounded() * step, d = p.distance(to: start)
        return CGPoint(x: start.x + cos(angle) * d, y: start.y + sin(angle) * d)
    }
    private func squared(_ p: CGPoint) -> CGPoint {
        let dx = p.x - start.x, dy = p.y - start.y, s = max(abs(dx), abs(dy))
        return CGPoint(x: start.x + (dx < 0 ? -s : s), y: start.y + (dy < 0 ? -s : s))
    }

    // MARK: Text
    // Typed straight onto the canvas with a still caret. A system text field animates its caret, which made
    // macOS blend the whole screen again on every frame.

    private func display(_ e: Editing) -> Annotation {
        var a = e.item
        if case .text(_, let o) = a.shape { a.shape = .text(String(e.text[..<e.caret]) + e.marked + String(e.text[e.caret...]), o) }
        return a
    }
    private func beginText(at p: CGPoint, existing: Annotation?) {
        selectedID = nil
        var a = existing ?? Annotation(id: drawing.nextID(), shape: .text("", p), color: color, width: lineWidth)
        if existing == nil { a.shape = .text("", CGPoint(x: p.x, y: p.y - a.fontSize * 0.6)) }
        guard case .text(let s, _) = a.shape else { return }
        editing = Editing(item: a, text: Array(s), caret: s.count)
        window?.makeFirstResponder(self)
        onSelect(a)
        needsDisplay = true
    }
    private func caretRect(_ e: Editing) -> CGRect {
        guard case .text(_, let o) = e.item.shape else { return .zero }
        let lines = (String(e.text[..<e.caret]) + e.marked).components(separatedBy: "\n")
        let h = Renderer.textSize("X", fontSize: e.item.fontSize).height
        return CGRect(x: o.x + Renderer.textSize(lines.last ?? "", fontSize: e.item.fontSize).width, y: o.y + h * CGFloat(lines.count - 1), width: 2, height: h)
    }
    private func drawEditing(_ e: Editing, _ ctx: CGContext) {
        let caret = caretRect(e), frame = display(e).bounds.union(caret).insetBy(dx: -6, dy: -4)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 5, cornerHeight: 5, transform: nil)); ctx.strokePath()
        ctx.setFillColor(NSColor.controlAccentColor.cgColor); ctx.fill(caret)
    }
    private func edit(_ change: (inout Editing) -> Void) {
        guard var e = editing else { return }
        let before = display(e).bounds.union(caretRect(e))
        change(&e)
        editing = e
        refresh(before, display(e).bounds.union(caretRect(e)))
    }
    func commitText() {
        guard let e = editing else { return }
        editing = nil
        inputContext?.discardMarkedText()
        window?.makeFirstResponder(superview)
        var a = e.item
        guard case .text(_, let o) = a.shape else { return }
        let s = String(e.text).trimmingCharacters(in: .whitespacesAndNewlines)
        a.shape = .text(s, o)
        let exists = drawing.items.contains { $0.id == a.id }
        if s.isEmpty { if exists { drawing.remove(id: a.id) } } else {
            if exists { drawing.replace(a) } else { drawing.add(a) }
            selectedID = a.id
        }
        changed()
    }
    func paste() {
        if let s = NSPasteboard.general.string(forType: .string) { insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    override func keyDown(with e: NSEvent) {
        guard isEditingText else { return super.keyDown(with: e) }
        if !hasMarkedText() {
            if e.keyCode == 53 { return commitText() }
            if e.keyCode == 36 || e.keyCode == 76 {
                if e.modifierFlags.isDisjoint(with: [.shift, .option]) { return commitText() }
                return insertText("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        interpretKeyEvents([e])
    }
    func insertText(_ string: Any, replacementRange: NSRange) {
        let s = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        edit { e in
            e.marked = ""
            // A long press on a letter asks to swap the one just typed for its accented form.
            if replacementRange.location != NSNotFound, replacementRange.length > 0, replacementRange.length <= e.caret {
                e.text.removeSubrange((e.caret - replacementRange.length)..<e.caret); e.caret -= replacementRange.length
            }
            let new = Array(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
            e.text.insert(contentsOf: new, at: e.caret); e.caret += new.count
        }
    }
    override func doCommand(by sel: Selector) {
        edit { e in
            func lineStart() -> Int { (e.text[..<e.caret].lastIndex(of: "\n") ?? -1) + 1 }
            func wordStart() -> Int {
                var i = e.caret
                while i > 0, e.text[i - 1].isWhitespace { i -= 1 }
                while i > 0, !e.text[i - 1].isWhitespace { i -= 1 }
                return i
            }
            func cut(from i: Int) { e.text.removeSubrange(i..<e.caret); e.caret = i }
            switch sel {
            case #selector(deleteBackward(_:)): if e.caret > 0 { cut(from: e.caret - 1) }
            case #selector(deleteWordBackward(_:)): cut(from: wordStart())
            case #selector(deleteToBeginningOfLine(_:)): cut(from: lineStart())
            case #selector(deleteForward(_:)): if e.caret < e.text.count { e.text.remove(at: e.caret) }
            case #selector(moveLeft(_:)): e.caret = max(0, e.caret - 1)
            case #selector(moveRight(_:)): e.caret = min(e.text.count, e.caret + 1)
            case #selector(moveWordLeft(_:)): e.caret = wordStart()
            case #selector(moveToBeginningOfLine(_:)), #selector(moveToLeftEndOfLine(_:)): e.caret = lineStart()
            case #selector(moveToEndOfLine(_:)), #selector(moveToRightEndOfLine(_:)): e.caret = e.text[e.caret...].firstIndex(of: "\n") ?? e.text.count
            default: break
            }
        }
    }
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        edit { $0.marked = (string as? NSAttributedString)?.string ?? string as? String ?? "" }
    }
    func unmarkText() { if let m = editing?.marked, !m.isEmpty { insertText(m, replacementRange: NSRange(location: NSNotFound, length: 0)) } }
    func selectedRange() -> NSRange { NSRange(location: String(editing?.text[..<(editing?.caret ?? 0)] ?? []).utf16.count, length: 0) }
    func markedRange() -> NSRange {
        guard hasMarkedText() else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: selectedRange().location, length: editing!.marked.utf16.count)
    }
    func hasMarkedText() -> Bool { editing?.marked.isEmpty == false }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let e = editing, let window else { return .zero }
        return window.convertToScreen(convert(caretRect(e), to: nil))
    }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}
