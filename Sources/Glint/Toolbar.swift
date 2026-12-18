import AppKit
import GlintCore

private final class BarButton: NSButton {
    var isOn = false { didSet { if oldValue != isOn { needsDisplay = true } } }
    private var hover = false { didSet { needsDisplay = true } }
    var prominent = false
    var tip = ""
    var onHover: (BarButton?) -> Void = { _ in }

    convenience init(symbol: String, label: String, key: String = "", title: String = "", width: CGFloat = 32, pointSize: CGFloat = 14, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))
        tip = key.isEmpty ? label : "\(label)   \(key)"
        setAccessibilityLabel(label)
        isBordered = false; refusesFirstResponder = true
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        imageHugsTitle = true
        attributedTitle = NSAttributedString(string: title.isEmpty ? "" : " " + title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        self.target = target; self.action = action
        widthAnchor.constraint(equalToConstant: title.isEmpty ? width : 78).isActive = true
        heightAnchor.constraint(equalToConstant: 32).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }   // Keeps every button exactly as tall as the next.
    override func mouseEntered(with e: NSEvent) { hover = true; onHover(self) }
    override func mouseExited(with e: NSEvent) { hover = false; onHover(nil) }
    override func draw(_ r: NSRect) {
        let fill: NSColor? = prominent ? (hover ? .controlAccentColor.blended(withFraction: 0.15, of: .black) : .controlAccentColor)
            : isOn ? .controlAccentColor.withAlphaComponent(0.18) : hover && isEnabled ? .labelColor.withAlphaComponent(0.08) : nil
        if let fill { fill.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill() }
        contentTintColor = prominent ? .white : isOn ? .controlAccentColor : .labelColor
        super.draw(r)
    }
}

private final class Swatch: NSButton {
    var color = RGBA(0, 0, 0)
    var isOn = false { didSet { if oldValue != isOn { needsDisplay = true } } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: isOn ? 5 : 3.5, dy: isOn ? 5 : 3.5))
        NSColor(cgColor: color.cgColor)?.setFill(); dot.fill()
        NSColor.labelColor.withAlphaComponent(0.25).setStroke(); dot.lineWidth = 0.5; dot.stroke()
        if isOn {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            NSColor.controlAccentColor.setStroke(); ring.lineWidth = 2; ring.stroke()
        }
    }
}

/// Small dark label used for button tips and the size readout.
final class TagView: NSView {
    private let label = NSTextField(labelWithString: "")
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = CGColor(gray: 0.1, alpha: 0.92); layer?.cornerRadius = 6
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); label.textColor = .white
        addSubview(label)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    var text: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue; label.sizeToFit()
            setFrameSize(CGSize(width: label.frame.width + 14, height: label.frame.height + 8))
            label.setFrameOrigin(CGPoint(x: 7, y: 4))
        }
    }
}

final class ToolbarView: NSView {
    enum Action: Int { case undo, redo, pin, cancel, save, copy, duplicate, delete }

    static let tools: [(tool: Tool, symbol: String, label: String, key: String)] = [
        (.select, "cursorarrow", "Select, move and resize", "v"), (.arrow, "arrow.up.right", "Arrow", "a"), (.line, "line.diagonal", "Line", "l"),
        (.box, "rectangle", "Box", "b"), (.circle, "circle", "Circle", "o"), (.pen, "scribble", "Pen", "p"),
        (.highlighter, "highlighter", "Highlighter", "h"), (.text, "textformat", "Text", "t"),
        (.step, "1.circle", "Numbered step", "n"), (.blur, "drop.halffull", "Blur", "x"),
    ]

    var onTool: (Tool) -> Void = { _ in }
    var onColor: (RGBA) -> Void = { _ in }
    var onWidth: (CGFloat, Bool) -> Void = { _, _ in }
    var onAction: (Action) -> Void = { _ in }
    /// Asks for the format menu of Copy or Save, opened from the given button.
    var onFormats: (Action, NSView) -> Void = { _, _ in }
    /// The tip to show and the middle of its button, or nil to hide it.
    var onTip: ((String, CGFloat)?) -> Void = { _ in }
    private var toolButtons: [BarButton] = []
    private var swatches: [Swatch] = []
    private var slider: NSSlider!
    private var actions: [Action: BarButton] = [:]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 2
        row.edgeInsets = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
        for (i, t) in Self.tools.enumerated() {
            let b = BarButton(symbol: t.symbol, label: t.label, key: t.key.uppercased(), target: self, action: #selector(pickTool))
            b.tag = i; toolButtons.append(b); row.addArrangedSubview(b); watch(b)
        }
        divider(row)
        for (i, c) in Prefs.palette.enumerated() {
            let s = Swatch(frame: .zero)
            s.title = ""; s.isBordered = false; s.color = c.color; s.tag = i; s.refusesFirstResponder = true
            s.setAccessibilityLabel(c.name)
            s.target = self; s.action = #selector(pickColor); s.isOn = i == Prefs.colorIndex
            s.widthAnchor.constraint(equalToConstant: 24).isActive = true
            s.heightAnchor.constraint(equalToConstant: 24).isActive = true
            swatches.append(s); row.addArrangedSubview(s)
        }
        divider(row)
        slider = NSSlider(value: Double(Prefs.lineWidth), minValue: Annotation.widths.lowerBound, maxValue: Annotation.widths.upperBound, target: self, action: #selector(pickWidth))
        slider.controlSize = .small; slider.refusesFirstResponder = true; slider.isContinuous = true
        slider.setAccessibilityLabel("Size")
        slider.widthAnchor.constraint(equalToConstant: 96).isActive = true
        for (v, size) in [(dot(5), 6.0), (slider!, 6.0), (dot(11), 2.0)] as [(NSView, CGFloat)] { row.addArrangedSubview(v); row.setCustomSpacing(size, after: v) }
        divider(row)
        add(row, "plus.square.on.square", "Duplicate", "⌘D", .duplicate)
        add(row, "trash", "Delete", "⌫", .delete)
        add(row, "arrow.uturn.backward", "Undo", "⌘Z", .undo)
        add(row, "arrow.uturn.forward", "Redo", "⇧⌘Z", .redo)
        divider(row)
        add(row, "xmark", "Cancel", "Esc", .cancel)
        add(row, "pin", "Pin on screen", "", .pin)
        add(row, "square.and.arrow.down", "Save", "⌘S", .save)
        row.setCustomSpacing(8, after: chevron(row, "Save as", .save))
        add(row, "doc.on.doc", "Copy to clipboard", "Return", .copy, title: "Copy").prominent = true
        row.setCustomSpacing(1, after: actions[.copy]!)
        chevron(row, "Copy as", .copy).prominent = true

        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        frame.size = row.fittingSize
        show(tool: .select); show(canUndo: false, canRedo: false); show(selected: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with e: NSEvent) {}   // Clicks between buttons must not reach the overlay.

    // A solid fill and a ready-made shadow outline: a blurred panel makes macOS redo the blend on every frame.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard let l = layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            l.backgroundColor = NSColor.windowBackgroundColor.cgColor
            l.borderColor = NSColor.separatorColor.cgColor
        }
        l.cornerRadius = 14; l.cornerCurve = .continuous; l.borderWidth = 0.5
        l.masksToBounds = false
        l.shadowColor = .black; l.shadowOpacity = 0.35; l.shadowRadius = 14; l.shadowOffset = CGSize(width: 0, height: -4)
        l.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    private func dot(_ size: CGFloat) -> NSView {
        let v = NSImageView(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: size, weight: .regular))!)
        v.contentTintColor = .secondaryLabelColor
        return v
    }
    private func divider(_ row: NSStackView) {
        let d = NSBox(); d.boxType = .separator
        d.heightAnchor.constraint(equalToConstant: 20).isActive = true
        if let last = row.arrangedSubviews.last { row.setCustomSpacing(9, after: last) }
        row.addArrangedSubview(d); row.setCustomSpacing(9, after: d)
    }
    @discardableResult private func add(_ row: NSStackView, _ symbol: String, _ label: String, _ key: String, _ a: Action, title: String = "") -> BarButton {
        let b = BarButton(symbol: symbol, label: label, key: key, title: title, target: self, action: #selector(act))
        b.tag = a.rawValue; actions[a] = b; row.addArrangedSubview(b); watch(b); return b
    }
    @discardableResult private func chevron(_ row: NSStackView, _ label: String, _ a: Action) -> BarButton {
        if let b = actions[a] { row.setCustomSpacing(a == .copy ? 1 : 0, after: b) }
        let b = BarButton(symbol: "chevron.down", label: label, width: 20, pointSize: 9, target: self, action: #selector(formats))
        b.tag = a.rawValue; row.addArrangedSubview(b); watch(b); return b
    }
    @objc private func formats(_ b: NSButton) { if let a = Action(rawValue: b.tag) { onFormats(a, b) } }
    private func watch(_ b: BarButton) {
        b.onHover = { [weak self] b in self?.onTip(b.map { b in (b.tip, self?.convert(CGPoint(x: b.bounds.midX, y: 0), from: b).x ?? 0) }) }
    }

    func show(tool: Tool) { for (i, b) in toolButtons.enumerated() { b.isOn = Self.tools[i].tool == tool } }
    func show(canUndo: Bool, canRedo: Bool) { actions[.undo]?.isEnabled = canUndo; actions[.redo]?.isEnabled = canRedo }
    /// Makes the colours and slider follow the selected drawing.
    func show(selected a: Annotation?) {
        actions[.delete]?.isEnabled = a != nil; actions[.duplicate]?.isEnabled = a != nil
        guard let a else { return }
        slider.doubleValue = Double(a.width)
        for (i, s) in swatches.enumerated() { s.isOn = Prefs.palette[i].color == a.color }
    }

    @objc private func pickTool(_ b: NSButton) { onTool(Self.tools[b.tag].tool) }
    @objc private func pickColor(_ b: NSButton) {
        Prefs.colorIndex = b.tag
        for s in swatches { s.isOn = s.tag == b.tag }
        onColor(Prefs.palette[b.tag].color)
    }
    @objc private func pickWidth(_ s: NSSlider) {
        let done = NSApp.currentEvent?.type != .leftMouseDragged && NSApp.currentEvent?.type != .leftMouseDown
        if done { Prefs.lineWidth = CGFloat(s.doubleValue) }
        onWidth(CGFloat(s.doubleValue), done)
    }
    @objc private func act(_ b: NSButton) { if let a = Action(rawValue: b.tag) { onAction(a) } }
}
