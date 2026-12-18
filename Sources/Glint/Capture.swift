import AppKit
import AudioToolbox
import ImageIO
import GlintCore
import ScreenCaptureKit
import UniformTypeIdentifiers

struct Shot: @unchecked Sendable {
    let image: CGImage
    let scale: CGFloat
    var isWindow = false
}

enum Capture {
    enum Failure: Error { case notFound }

    /// On-screen windows, front to back, in global points with y pointing down.
    static func windows() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? CGWindowID, let layer = w[kCGWindowLayer as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: b),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { return nil }
            return WindowInfo(id: id, frame: frame, layer: layer)
        }
    }

    static func screens(_ ids: [CGDirectDisplayID]) async throws -> [CGDirectDisplayID: Shot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var out: [CGDirectDisplayID: Shot] = [:]
        for id in ids {
            guard let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            out[id] = try await shoot(SCContentFilter(display: display, excludingWindows: []))
        }
        if out.isEmpty { throw Failure.notFound }
        return out
    }

    static func window(_ id: CGWindowID) async throws -> Shot {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: { $0.windowID == id }) else { throw Failure.notFound }
        return try await shoot(SCContentFilter(desktopIndependentWindow: w))
    }

    private static func shoot(_ filter: SCContentFilter) async throws -> Shot {
        let c = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
        c.width = Int((filter.contentRect.width * scale).rounded())
        c.height = Int((filter.contentRect.height * scale).rounded())
        c.showsCursor = false
        c.captureResolution = .best
        c.ignoreShadowsSingleWindow = true   // Glint draws its own, so the size stays exact.
        c.backgroundColor = .clear
        return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c), scale: scale)
    }
}

enum Output {
    static func png(_ shot: Shot) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * shot.scale
        CGImageDestinationAddImage(d, shot.image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }

    static func jpg(_ shot: Shot) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * shot.scale
        CGImageDestinationAddImage(d, shot.image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi, kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }

    /// Only window shots have anything see-through, so other shots pass straight through.
    static func prepare(_ shot: Shot, as format: Format, shadow: Bool) -> Shot {
        guard shot.isWindow else { return shot }
        let image = format == .transparent ? (shadow ? Renderer.withShadow(shot.image, scale: shot.scale) : shot.image) : Renderer.flattened(shot.image)
        return Shot(image: image ?? shot.image, scale: shot.scale)
    }

    @MainActor static func copy(_ shot: Shot) {
        let format = Prefs.copyFormat, shadow = Prefs.windowShadow
        Task {
            let (jpeg, image) = await Task.detached(priority: .userInitiated) { () -> (Data?, Data?) in
                let ready = prepare(shot, as: format, shadow: shadow)
                return (format == .jpg ? jpg(ready) : nil, png(ready))
            }.value
            guard let image else { return fail("The screenshot couldn't be copied.") }
            let item = NSPasteboardItem()
            // JPG goes first. Some apps only paste PNG, so the same picture is there for them too.
            if let jpeg { item.setData(jpeg, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) }
            item.setData(image, forType: .png)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
            chime()
            trimMemory()
        }
    }

    @MainActor static func save(_ shot: Shot) {
        let folder = Prefs.saveFolder, format = Prefs.saveFormat, shadow = Prefs.windowShadow
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let ready = prepare(shot, as: format, shadow: shadow)
                    guard let data = format == .jpg ? jpg(ready) : png(ready) else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: freeURL(in: folder, ext: format.fileExtension), options: .withoutOverwriting)
                }.value
                chime()
            } catch {
                fail("The screenshot couldn't be saved to \(folder.lastPathComponent).", error.localizedDescription)
            }
            trimMemory()
        }
    }

    static func freeURL(in folder: URL, ext: String, date: Date = Date()) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Glint " + f.string(from: date)
        var url = folder.appendingPathComponent(name + "." + ext), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(name) (\(n)).\(ext)"); n += 1 }
        return url
    }

    @MainActor static func fail(_ title: String, _ detail: String = "") {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    @MainActor private static func chime() {
        guard Prefs.playSound else { return }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(URL(fileURLWithPath: "/System/Library/Sounds/Pop.aiff") as CFURL, &id) == noErr else { return }
        AudioServicesPlaySystemSoundWithCompletion(id) { AudioServicesDisposeSystemSoundID(id) }
    }
}

/// Hands freed screenshot memory back to macOS straight away.
@MainActor func trimMemory() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { malloc_zone_pressure_relief(nil, 0) }
}
