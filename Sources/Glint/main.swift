import AppKit
import GlintCore

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self; state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { let run = run; DispatchQueue.main.async { run() } }
}

@MainActor func formatItems(copy: Bool, then: @escaping () -> Void = {}) -> [NSMenuItem] {
    let now = copy ? Prefs.copyFormat : Prefs.saveFormat
    return Format.allCases.map { f in
        ActionItem(f.title, on: f == now) { if copy { Prefs.copyFormat = f } else { Prefs.saveFormat = f }; then() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = AppDelegate()
    private var status: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        #if GLINT_CHECKS
        if Checks.run(CommandLine.arguments) { return }
        #endif
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = Glyph.menuBar()
        status.button?.setAccessibilityLabel("Glint")
        let m = NSMenu()
        m.delegate = self
        status.menu = m
        NSApp.mainMenu = mainMenu()
        HotKey.shared.action = { Session.begin() }
        if CommandLine.arguments.contains("--quiet") { return }   // For measuring idle memory.
        if !HotKey.shared.register(Prefs.shortcut) {
            Output.fail("Another app already uses \(Prefs.shortcut.label).", "Choose a different shortcut in Settings.")
            SettingsWindow.show()
        } else if !CGPreflightScreenCaptureAccess() {
            SettingsWindow.show()
        }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { SettingsWindow.show(); return false }

    /// Built each time it opens, so the shortcut and ticked formats are always current.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: Selector?, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = flags
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            m.addItem(i)
            return i
        }
        let (key, flags) = Prefs.shortcut.menuKey
        add("Capture", "viewfinder", #selector(capture), key, flags).target = self
        m.addItem(.separator())
        for copy in [true, false] {
            let sub = NSMenu()
            for i in formatItems(copy: copy) { sub.addItem(i) }
            add(copy ? "Copy As" : "Save As", copy ? "doc.on.doc" : "square.and.arrow.down", nil).submenu = sub
        }
        m.addItem(.separator())
        add("Settings…", "gearshape", #selector(settings), ",").target = self
        m.addItem(.separator())
        _ = add("Quit Glint", "power", #selector(NSApplication.terminate(_:)), "q")
    }
    @objc private func capture() {
        // Wait for the menu to fade so it isn't in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Session.begin() }
    }
    @objc private func settings() { SettingsWindow.show() }

    private func mainMenu() -> NSMenu {
        let main = NSMenu(), app = NSMenu()
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit Glint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        return main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = AppDelegate.shared
    app.run()
}
