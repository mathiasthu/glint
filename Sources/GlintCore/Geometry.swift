import CoreGraphics

extension CGRect {
    public init(_ a: CGPoint, _ b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    func ellipseContains(_ p: CGPoint) -> Bool {
        guard width > 0, height > 0 else { return false }
        let x = (p.x - midX) / (width / 2), y = (p.y - midY) / (height / 2)
        return x * x + y * y <= 1
    }
    /// Snaps to whole pixels so crops are never blurred.
    public func pixelAligned(scale: CGFloat) -> CGRect {
        let x0 = (minX * scale).rounded() / scale, y0 = (minY * scale).rounded() / scale
        let x1 = (maxX * scale).rounded() / scale, y1 = (maxY * scale).rounded() / scale
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

extension CGPoint {
    public func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
    func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
        guard len > 0 else { return distance(to: a) }
        let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / len))
        return distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

public struct WindowInfo: Equatable, Sendable {
    public let id: CGWindowID
    public let frame: CGRect
    public let layer: Int
    public init(id: CGWindowID, frame: CGRect, layer: Int) { self.id = id; self.frame = frame; self.layer = layer }
}

/// `windows` must be ordered front to back. Returns nil over the empty desktop.
public func pickWindow(at p: CGPoint, in windows: [WindowInfo]) -> WindowInfo? {
    windows.first { $0.layer == 0 && $0.frame.width >= 40 && $0.frame.height >= 40 && $0.frame.contains(p) }
}

public enum Handle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    public func point(in r: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .top: CGPoint(x: r.midX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .right: CGPoint(x: r.maxX, y: r.midY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        case .bottom: CGPoint(x: r.midX, y: r.maxY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .left: CGPoint(x: r.minX, y: r.midY)
        }
    }
    public var opposite: Handle {
        switch self {
        case .topLeft: .bottomRight
        case .top: .bottom
        case .topRight: .bottomLeft
        case .right: .left
        case .bottomRight: .topLeft
        case .bottom: .top
        case .bottomLeft: .topRight
        case .left: .right
        }
    }
    public static func hit(_ p: CGPoint, in r: CGRect, slop: CGFloat = 8) -> Handle? {
        allCases.first { $0.point(in: r).distance(to: p) <= slop }
    }
    public func resize(_ r: CGRect, to p: CGPoint, within limit: CGRect) -> CGRect {
        let q = CGPoint(x: min(max(p.x, limit.minX), limit.maxX), y: min(max(p.y, limit.minY), limit.maxY))
        var x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.maxY
        switch self { case .topLeft, .left, .bottomLeft: x0 = q.x; case .topRight, .right, .bottomRight: x1 = q.x; default: break }
        switch self { case .topLeft, .top, .topRight: y0 = q.y; case .bottomLeft, .bottom, .bottomRight: y1 = q.y; default: break }
        return CGRect(CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y1))
    }
}

/// Places the toolbar below the selection, else above it, else inside its bottom edge.
public func toolbarOrigin(size: CGSize, selection s: CGRect, screen: CGRect, gap: CGFloat = 10) -> CGPoint {
    let x = min(max(s.midX - size.width / 2, screen.minX + gap), screen.maxX - size.width - gap)
    let y: CGFloat
    if s.maxY + gap + size.height + gap <= screen.maxY { y = s.maxY + gap }
    else if s.minY - gap - size.height >= screen.minY + gap { y = s.minY - gap - size.height }
    else { y = min(s.maxY, screen.maxY) - size.height - gap * 2 }
    return CGPoint(x: x, y: y)
}
