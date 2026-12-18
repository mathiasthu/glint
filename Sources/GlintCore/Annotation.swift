import CoreGraphics

/// All coordinates are points, relative to the captured image, with y pointing down.
public enum Tool: String, CaseIterable, Sendable {
    case select, arrow, line, box, circle, pen, highlighter, text, step, blur
}

public struct RGBA: Equatable, Sendable {
    public var r, g, b, a: CGFloat
    public init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public func withAlpha(_ alpha: CGFloat) -> RGBA { RGBA(r, g, b, alpha) }
    var isLight: Bool { 0.299 * r + 0.587 * g + 0.114 * b > 0.65 }
}

public struct Annotation: Equatable, Sendable, Identifiable {
    public enum Shape: Equatable, Sendable {
        case arrow(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case box(CGRect)
        case circle(CGRect)
        case pen([CGPoint])
        case highlighter([CGPoint])
        case text(String, CGPoint)
        case step(Int, CGPoint)
        case blur(CGRect)
    }

    public let id: Int
    public var shape: Shape
    public var color: RGBA
    public var width: CGFloat

    public init(id: Int, shape: Shape, color: RGBA, width: CGFloat) {
        self.id = id; self.shape = shape; self.color = color; self.width = width
    }

    public var fontSize: CGFloat { 10 + width * 3 }
    public var stepRadius: CGFloat { 9 + width * 1.2 }
    var strokeWidth: CGFloat {
        if case .highlighter = shape { return width * 4 + 4 }
        return width
    }

    /// Area the annotation covers, including its stroke.
    public var bounds: CGRect {
        let pad = strokeWidth / 2
        switch shape {
        case .arrow(let a, let b):
            return CGRect(a, b).insetBy(dx: -(pad + width * 2), dy: -(pad + width * 2))
        case .line(let a, let b):
            return CGRect(a, b).insetBy(dx: -pad, dy: -pad)
        case .box(let r), .circle(let r):
            return r.insetBy(dx: -pad, dy: -pad)
        case .blur(let r):
            return r
        case .pen(let p), .highlighter(let p):
            guard let first = p.first else { return .null }
            let r = p.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            return r.insetBy(dx: -pad, dy: -pad)
        case .text(let s, let o):
            return CGRect(origin: o, size: Renderer.textSize(s, fontSize: fontSize))
        case .step(_, let c):
            return CGRect(x: c.x - stepRadius, y: c.y - stepRadius, width: stepRadius * 2, height: stepRadius * 2)
        }
    }

    public func contains(_ p: CGPoint, slop: CGFloat = 5) -> Bool {
        let reach = strokeWidth / 2 + slop
        switch shape {
        case .arrow(let a, let b), .line(let a, let b):
            return p.distance(toSegment: a, b) <= reach
        case .box(let r):
            let inner = r.insetBy(dx: reach, dy: reach)
            return r.insetBy(dx: -reach, dy: -reach).contains(p) && (inner.isNull || !inner.contains(p))
        case .circle(let r):
            guard r.width > 0, r.height > 0 else { return false }
            let outer = r.insetBy(dx: -reach, dy: -reach), inner = r.insetBy(dx: reach, dy: reach)
            return outer.ellipseContains(p) && (inner.isNull || !inner.ellipseContains(p))
        case .pen(let pts), .highlighter(let pts):
            if pts.count == 1 { return p.distance(to: pts[0]) <= reach }
            return zip(pts, pts.dropFirst()).contains { p.distance(toSegment: $0, $1) <= reach }
        case .text, .step, .blur:
            return bounds.insetBy(dx: -slop, dy: -slop).contains(p)
        }
    }

    public func moved(by d: CGVector) -> Annotation {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        var copy = self
        switch shape {
        case .arrow(let a, let b): copy.shape = .arrow(m(a), m(b))
        case .line(let a, let b): copy.shape = .line(m(a), m(b))
        case .box(let r): copy.shape = .box(r.offsetBy(dx: d.dx, dy: d.dy))
        case .circle(let r): copy.shape = .circle(r.offsetBy(dx: d.dx, dy: d.dy))
        case .blur(let r): copy.shape = .blur(r.offsetBy(dx: d.dx, dy: d.dy))
        case .pen(let p): copy.shape = .pen(p.map(m))
        case .highlighter(let p): copy.shape = .highlighter(p.map(m))
        case .text(let s, let o): copy.shape = .text(s, m(o))
        case .step(let n, let c): copy.shape = .step(n, m(c))
        }
        return copy
    }
}

/// A point on a selected drawing that can be dragged.
public enum Grip: Equatable, Sendable { case start, end, frame(Handle) }

extension Annotation {
    public static let widths: ClosedRange<CGFloat> = 1...12
    public var isText: Bool { if case .text = shape { true } else { false } }
    public var isStep: Bool { if case .step = shape { true } else { false } }
    public var isBlur: Bool { if case .blur = shape { true } else { false } }

    private static func extent(_ pts: [CGPoint]) -> CGRect {
        guard let f = pts.first else { return .zero }
        return pts.reduce(CGRect(origin: f, size: .zero)) { CGRect(CGPoint(x: min($0.minX, $1.x), y: min($0.minY, $1.y)), CGPoint(x: max($0.maxX, $1.x), y: max($0.maxY, $1.y))) }
    }
    public var gripFrame: CGRect {
        switch shape {
        case .box(let r), .circle(let r), .blur(let r): r
        case .pen(let p), .highlighter(let p): Self.extent(p)
        default: bounds
        }
    }
    public var grips: [(grip: Grip, point: CGPoint)] {
        switch shape {
        case .arrow(let a, let b), .line(let a, let b): return [(.start, a), (.end, b)]
        case .box(let r), .circle(let r), .blur(let r): return Handle.allCases.map { (.frame($0), $0.point(in: r)) }
        default:
            let r = gripFrame
            return [Handle.topLeft, .topRight, .bottomRight, .bottomLeft].map { (.frame($0), $0.point(in: r)) }
        }
    }
    public func grip(at p: CGPoint, slop: CGFloat = 8) -> Grip? {
        grips.filter { $0.point.distance(to: p) <= slop }.min { $0.point.distance(to: p) < $1.point.distance(to: p) }?.grip
    }

    /// The drawing after dragging one of its grips from its current place to `p`.
    public func dragged(_ grip: Grip, to p: CGPoint) -> Annotation {
        var copy = self
        let anywhere = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
        switch (shape, grip) {
        case (.arrow(_, let b), .start): copy.shape = .arrow(p, b)
        case (.arrow(let a, _), .end): copy.shape = .arrow(a, p)
        case (.line(_, let b), .start): copy.shape = .line(p, b)
        case (.line(let a, _), .end): copy.shape = .line(a, p)
        case (.box(let r), .frame(let h)): copy.shape = .box(h.resize(r, to: p, within: anywhere))
        case (.circle(let r), .frame(let h)): copy.shape = .circle(h.resize(r, to: p, within: anywhere))
        case (.blur(let r), .frame(let h)): copy.shape = .blur(h.resize(r, to: p, within: anywhere))
        case (.pen(let pts), .frame(let h)): copy.shape = .pen(Self.fit(pts, h.resize(gripFrame, to: p, within: anywhere)))
        case (.highlighter(let pts), .frame(let h)): copy.shape = .highlighter(Self.fit(pts, h.resize(gripFrame, to: p, within: anywhere)))
        case (.text(let s, _), .frame(let h)):
            let r = bounds, anchor = h.opposite.point(in: r)
            copy.width = (min(max(fontSize * grow(h, p, r), 11), 160) - 10) / 3
            let size = Renderer.textSize(s, fontSize: copy.fontSize)
            copy.shape = .text(s, CGPoint(x: anchor.x == r.minX ? r.minX : r.maxX - size.width, y: anchor.y == r.minY ? r.minY : r.maxY - size.height))
        case (.step(let n, let c), .frame(let h)):
            let r = bounds, anchor = h.opposite.point(in: r)
            copy.width = (min(max(stepRadius * grow(h, p, r), 10), 90) - 9) / 1.2
            let k = copy.stepRadius
            copy.shape = .step(n, CGPoint(x: anchor.x + (c.x > anchor.x ? k : -k), y: anchor.y + (c.y > anchor.y ? k : -k)))
        default: break
        }
        return copy
    }
    private func grow(_ h: Handle, _ p: CGPoint, _ r: CGRect) -> CGFloat {
        let anchor = h.opposite.point(in: r), full = h.point(in: r).distance(to: anchor)
        return full > 0 ? p.distance(to: anchor) / full : 1
    }
    private static func fit(_ pts: [CGPoint], _ to: CGRect) -> [CGPoint] {
        let from = extent(pts)
        return pts.map { CGPoint(x: from.width < 0.5 ? $0.x : to.minX + ($0.x - from.minX) / from.width * to.width,
                                 y: from.height < 0.5 ? $0.y : to.minY + ($0.y - from.minY) / from.height * to.height) }
    }
    public func duplicated(id: Int) -> Annotation {
        var d = Annotation(id: id, shape: shape, color: color, width: width)
        d = d.moved(by: CGVector(dx: 14, dy: 14))
        return d
    }
}

/// The drawn items plus undo history. History holds values, never bitmaps.
public struct Drawing: Sendable {
    public private(set) var items: [Annotation] = []
    private var past: [[Annotation]] = []
    private var future: [[Annotation]] = []
    private var lastID = 0
    private var amending: Int?

    public init() {}

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var nextStep: Int {
        1 + (items.compactMap { if case .step(let n, _) = $0.shape { return n } else { return nil } }.max() ?? 0)
    }

    public mutating func nextID() -> Int { lastID += 1; return lastID }

    private mutating func commit(_ new: [Annotation]) {
        amending = nil
        guard new != items else { return }
        past.append(items); future.removeAll(); items = new
    }
    public mutating func add(_ a: Annotation) { commit(items + [a]) }
    public mutating func remove(id: Int) { commit(items.filter { $0.id != id }) }
    public mutating func replace(_ a: Annotation) { commit(items.map { $0.id == a.id ? a : $0 }) }
    /// Like `replace`, but a run of changes to one item (dragging the slider, nudging) is a single undo step.
    public mutating func amend(_ a: Annotation) {
        if amending == a.id { items = items.map { $0.id == a.id ? a : $0 } } else { replace(a); amending = a.id }
    }
    public mutating func endAmend() { amending = nil }
    /// Shifts everything without a history entry, for when the selection's origin moves.
    public mutating func shiftAll(by d: CGVector) {
        func s(_ l: [Annotation]) -> [Annotation] { l.map { $0.moved(by: d) } }
        items = s(items); past = past.map(s); future = future.map(s)
    }
    public mutating func undo() {
        amending = nil
        guard let p = past.popLast() else { return }
        future.append(items); items = p
    }
    public mutating func redo() {
        amending = nil
        guard let f = future.popLast() else { return }
        past.append(items); items = f
    }
    public func topmost(at p: CGPoint) -> Annotation? { items.last { $0.contains(p) } }
}
