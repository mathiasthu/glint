import AppKit
import GlintCore

/// A shot floating above other windows. Drag to move, double-click to close.
@MainActor final class Pin: NSPanel {
    private static var open: Set<Pin> = []
    private var shot: Shot?

    static func show(_ shot: Shot, at origin: CGPoint) {
        let size = CGSize(width: CGFloat(shot.image.width) / shot.scale, height: CGFloat(shot.image.height) / shot.scale)
        let p = Pin(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.shot = shot
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.isMovableByWindowBackground = true
        let v = PinView(frame: CGRect(origin: .zero, size: size))
        v.wantsLayer = true
        v.layer?.contents = shot.image
        v.toolTip = "Drag to move, double-click to close"
        let m = NSMenu()
        for (title, action) in [("Copy", #selector(copyShot)), ("Save", #selector(saveShot)), ("Close", #selector(dismiss))] {
            m.addItem(withTitle: title, action: action, keyEquivalent: "").target = p
        }
        v.menu = m
        p.contentView = v
        p.orderFrontRegardless()
        open.insert(p)
    }
    @objc private func copyShot() { if let shot { Output.copy(shot) } }
    @objc private func saveShot() { if let shot { Output.save(shot) } }
    @objc func dismiss() { orderOut(nil); contentView = nil; shot = nil; Pin.open.remove(self); close(); trimMemory() }
}

private final class PinView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with e: NSEvent) { if e.clickCount == 2 { (window as? Pin)?.dismiss() } }
}
