import AppKit
import ServiceManagement

/// Click, then press the new keys. Esc keeps the old shortcut.
final class ShortcutButton: NSButton {
    private var recording = false { didSet { refresh() } }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self; action = #selector(toggle)
        setAccessibilityLabel("Capture shortcut")
        widthAnchor.constraint(equalToConstant: 130).isActive = true
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    private func refresh() { title = recording ? "Press new keys…" : Prefs.shortcut.label }
    @objc private func toggle() { recording ? stop() : begin() }
    private func begin() { HotKey.shared.unregister(); recording = true; window?.makeFirstResponder(self) }
    private func stop() { guard recording else { return }; recording = false; HotKey.shared.register(Prefs.shortcut) }
    override func resignFirstResponder() -> Bool { stop(); return super.resignFirstResponder() }
    override func viewWillMove(toWindow w: NSWindow?) { if w == nil { stop() }; super.viewWillMove(toWindow: w) }

    private func record(_ e: NSEvent) {
        if e.keyCode == 53 { return stop() }
        guard let s = Shortcut(event: e) else { return NSSound.beep() }
        let old = Prefs.shortcut
        if HotKey.shared.register(s) { Prefs.shortcut = s } else { NSSound.beep(); HotKey.shared.register(old) }
        recording = false
    }
    override func keyDown(with e: NSEvent) { recording ? record(e) : super.keyDown(with: e) }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: e) }
        record(e); return true
    }
}

/// Rounded groups of rows with the label on the left and the control on the right, like System Settings.
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var current: SettingsWindow?
    private let window: NSWindow
    private let folders = NSPopUpButton()
    private let accessIcon = NSImageView()
    private let accessLabel = NSTextField(labelWithString: "")
    private let accessButton = NSButton(title: "Open System Settings…", target: nil, action: nil)
    private var login: NSSwitch!

    static func show() {
        if current == nil { current = SettingsWindow() }
        NSApp.activate(ignoringOtherApps: true)
        current?.window.makeKeyAndOrderFront(nil)
    }
    /// For checking the layout without opening anything on screen.
    static func contentForSnapshot() -> NSWindow { SettingsWindow().window }

    private override init() {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "Glint Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self

        let icon = NSImageView(image: Glyph.icon(160).map { NSImage(cgImage: $0, size: CGSize(width: 80, height: 80)) } ?? NSImage())
        let name = NSTextField(labelWithString: "Glint")
        name.font = .systemFont(ofSize: 22, weight: .bold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let about = NSTextField(labelWithString: version.map { "Version \($0)" } ?? "Screenshots")
        about.textColor = .secondaryLabelColor
        let header = NSStackView(views: [icon, name, about])
        header.orientation = .vertical; header.spacing = 2; header.setCustomSpacing(4, after: icon)

        folders.target = self; folders.action = #selector(pickFolder)
        accessButton.target = self; accessButton.action = #selector(openPrivacy)
        login = toggle(SMAppService.mainApp.status == .enabled, #selector(setLogin))
        let access = NSStackView(views: [accessIcon, accessLabel, accessButton]); access.spacing = 5

        let stack = NSStackView(views: [
            header,
            group([row("Capture shortcut", ShortcutButton()), row("Screen Recording", access)]),
            group([row("Copy as", formats(Prefs.copyFormat, #selector(setCopy))), row("Save as", formats(Prefs.saveFormat, #selector(setSave))),
                   row("Save to", folders),
                   row("Window shadow", toggle(Prefs.windowShadow, #selector(setShadow)), note: "For window shots with a transparent background")]),
            group([row("Play a sound after a capture", toggle(Prefs.playSound, #selector(setSound))), row("Open at login", login)]),
        ])
        stack.orientation = .vertical; stack.spacing = 14; stack.setCustomSpacing(18, after: header)
        stack.edgeInsets = NSEdgeInsets(top: 30, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        refresh()
        window.setContentSize(stack.fittingSize)
        window.center()
    }

    private func group(_ rows: [NSView]) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical; stack.spacing = 0
        for (i, r) in rows.enumerated() {
            if i > 0 {
                let line = NSBox(); line.boxType = .separator
                stack.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
            }
            stack.addArrangedSubview(r)
            r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let box = NSBox()
        box.boxType = .custom; box.titlePosition = .noTitle
        box.fillColor = .quaternarySystemFill; box.borderWidth = 0; box.cornerRadius = 12
        box.contentViewMargins = .zero
        box.contentView = stack
        box.widthAnchor.constraint(equalToConstant: 440).isActive = true
        return box
    }
    private func row(_ title: String, _ control: NSView, note: String = "") -> NSView {
        let text = NSStackView(views: [NSTextField(labelWithString: title)])
        text.orientation = .vertical; text.alignment = .leading; text.spacing = 1
        if !note.isEmpty {
            let n = NSTextField(labelWithString: note)
            n.font = .systemFont(ofSize: 11); n.textColor = .secondaryLabelColor
            text.addArrangedSubview(n)
        }
        control.setAccessibilityLabel(title)
        let r = NSView()
        for v in [text, control] { v.translatesAutoresizingMaskIntoConstraints = false; r.addSubview(v) }
        NSLayoutConstraint.activate([
            r.heightAnchor.constraint(equalToConstant: note.isEmpty ? 42 : 52),
            text.leadingAnchor.constraint(equalTo: r.leadingAnchor, constant: 14), text.centerYAnchor.constraint(equalTo: r.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: r.trailingAnchor, constant: -12), control.centerYAnchor.constraint(equalTo: r.centerYAnchor),
            control.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 12),
        ])
        return r
    }
    private func toggle(_ on: Bool, _ a: Selector) -> NSSwitch {
        let s = NSSwitch(); s.controlSize = .small; s.state = on ? .on : .off; s.target = self; s.action = a; return s
    }
    private func formats(_ now: Format, _ a: Selector) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: Format.allCases.map(\.title))
        p.selectItem(at: Format.allCases.firstIndex(of: now) ?? 0)
        p.target = self; p.action = a
        return p
    }

    private func refresh() {
        let folder = Prefs.saveFolder, icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = CGSize(width: 16, height: 16)
        folders.removeAllItems()
        folders.addItem(withTitle: FileManager.default.displayName(atPath: folder.path))
        folders.lastItem?.image = icon
        folders.toolTip = folder.path
        folders.menu?.addItem(.separator())
        folders.addItem(withTitle: "Other…")
        let ok = CGPreflightScreenCaptureAccess()
        accessIcon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", accessibilityDescription: nil)
        accessIcon.contentTintColor = ok ? .systemGreen : .systemOrange
        accessLabel.stringValue = ok ? "Allowed" : "Not allowed"
        accessLabel.textColor = .secondaryLabelColor
        accessButton.isHidden = ok
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func pickFolder() {
        guard folders.indexOfSelectedItem > 0 else { return }
        folders.selectItem(at: 0)
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.directoryURL = Prefs.saveFolder; p.prompt = "Choose"
        p.beginSheetModal(for: window) { [weak self] r in
            if r == .OK, let u = p.url { Prefs.saveFolder = u; self?.refresh() }
        }
    }
    @objc private func setCopy(_ p: NSPopUpButton) { Prefs.copyFormat = Format.allCases[p.indexOfSelectedItem] }
    @objc private func setSave(_ p: NSPopUpButton) { Prefs.saveFormat = Format.allCases[p.indexOfSelectedItem] }
    @objc private func setShadow(_ s: NSSwitch) { Prefs.windowShadow = s.state == .on }
    @objc private func setSound(_ s: NSSwitch) { Prefs.playSound = s.state == .on }
    @objc private func setLogin(_ s: NSSwitch) {
        do { if s.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { Output.fail("The login setting couldn't be changed.", error.localizedDescription) }
        refresh()
    }
    @objc private func openPrivacy() {
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    func windowDidBecomeKey(_ n: Notification) { refresh() }
    func windowWillClose(_ n: Notification) {
        window.contentView = nil
        SettingsWindow.current = nil
        trimMemory()
    }
}
