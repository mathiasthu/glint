import AppKit
import Carbon.HIToolbox
import GlintCore

struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // Carbon flags
    var key: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | shiftKey), key: "S")

    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    /// Nil unless the keys include Control, Option or Command, or it is a function key.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        let code = Int(event.keyCode)
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                            kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let name: String
        if let i = functionKeys.firstIndex(of: code) { name = "F\(i + 1)" }
        else if code == kVK_Space { name = "Space" }
        else {
            guard m & (controlKey | optionKey | cmdKey) != 0,
                  let c = event.characters(byApplyingModifiers: [])?.uppercased(),
                  let u = c.unicodeScalars.first, u.value > 32, u.value < 0xF700, u.value != 127 else { return nil }
            name = c
        }
        if code == kVK_Space && m == 0 { return nil }
        self.init(keyCode: UInt32(code), modifiers: UInt32(m), key: name)
    }
    /// For showing the shortcut the standard way at the right of a menu item.
    var menuKey: (String, NSEvent.ModifierFlags) {
        var f: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if key == "Space" { return (" ", f) }
        if key.count > 1, let n = Int(key.dropFirst()), let u = UnicodeScalar(NSF1FunctionKey + n - 1) { return (String(Character(u)), f) }
        return (key.lowercased(), f)
    }
    init(keyCode: UInt32, modifiers: UInt32, key: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.key = key }
}

enum Format: String, CaseIterable, Sendable {
    case transparent, plain, jpg
    var title: String {
        switch self {
        case .transparent: "PNG, transparent background"
        case .plain: "PNG, screenshot only"
        case .jpg: "JPG"
        }
    }
    var fileExtension: String { self == .jpg ? "jpg" : "png" }
}

@MainActor enum Prefs {
    private static let d = UserDefaults.standard

    static var shortcut: Shortcut {
        get {
            guard let key = d.string(forKey: "shortcutKey") else { return .standard }
            return Shortcut(keyCode: UInt32(d.integer(forKey: "shortcutCode")), modifiers: UInt32(d.integer(forKey: "shortcutModifiers")), key: key)
        }
        set {
            d.set(newValue.key, forKey: "shortcutKey")
            d.set(Int(newValue.keyCode), forKey: "shortcutCode")
            d.set(Int(newValue.modifiers), forKey: "shortcutModifiers")
        }
    }
    static var saveFolder: URL {
        get {
            if let p = d.string(forKey: "saveFolder") { return URL(fileURLWithPath: p, isDirectory: true) }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        set { d.set(newValue.path, forKey: "saveFolder") }
    }
    static var copyFormat: Format {
        get { d.string(forKey: "copyFormat").flatMap(Format.init) ?? .transparent }
        set { d.set(newValue.rawValue, forKey: "copyFormat") }
    }
    static var saveFormat: Format {
        get { d.string(forKey: "saveFormat").flatMap(Format.init) ?? .transparent }
        set { d.set(newValue.rawValue, forKey: "saveFormat") }
    }
    static var windowShadow: Bool {
        get { d.object(forKey: "windowShadow") as? Bool ?? true }
        set { d.set(newValue, forKey: "windowShadow") }
    }
    static var playSound: Bool {
        get { d.object(forKey: "playSound") as? Bool ?? true }
        set { d.set(newValue, forKey: "playSound") }
    }
    static var colorIndex: Int {
        get { min(max(d.integer(forKey: "colorIndex"), 0), palette.count - 1) }
        set { d.set(newValue, forKey: "colorIndex") }
    }
    static var lineWidth: CGFloat {
        get { let v = d.double(forKey: "lineWidth"); return v == 0 ? 4 : min(max(v, 1), 12) }
        set { d.set(Double(newValue), forKey: "lineWidth") }
    }
    static let palette: [(name: String, color: RGBA)] = [
        ("Red", RGBA(0.96, 0.22, 0.24)), ("Orange", RGBA(1, 0.55, 0.1)), ("Yellow", RGBA(1, 0.82, 0.12)),
        ("Green", RGBA(0.16, 0.72, 0.4)), ("Blue", RGBA(0.1, 0.46, 0.96)), ("Black", RGBA(0.08, 0.08, 0.1)), ("White", RGBA(1, 1, 1)),
    ]
}
