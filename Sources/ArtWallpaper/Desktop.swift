import AppKit

/// Where finished wallpapers go: the real desktop or, in a dry run, a pretend one.
@MainActor protocol Desktop: AnyObject {
    func picture(on screen: NSScreen) -> URL?
    func show(_ file: URL, on screen: NSScreen) throws
}

final class RealDesktop: Desktop {
    func picture(on screen: NSScreen) -> URL? { NSWorkspace.shared.desktopImageURL(for: screen) }
    func show(_ file: URL, on screen: NSScreen) throws {
        try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true, .fillColor: NSColor.black])
    }
}

/// Only remembers what it was given. Tests change `pictures` to act as someone choosing a wallpaper in System Settings.
final class PretendDesktop: Desktop {
    var pictures: [CGDirectDisplayID: URL] = [:]
    func picture(on screen: NSScreen) -> URL? { pictures[screen.id] }
    func show(_ file: URL, on screen: NSScreen) { pictures[screen.id] = file }
}

extension NSScreen {
    var id: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
}
