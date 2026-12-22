import AppKit

/// Shows finished wallpapers and reads back what each screen shows.
///
/// macOS goes on reporting the old wallpaper for about a quarter of a second after a change. So for a second afterwards,
/// a report of something just replaced counts as what replaced it. Anything else is believed: someone chose it, or this is another Space.
@MainActor final class Desktop {
    let system: DesktopSystem
    private var latest: [CGDirectDisplayID: (file: URL, at: Date, replaced: Set<URL?>)] = [:]
    init(_ system: DesktopSystem) { self.system = system }

    private func recent(_ screen: NSScreen) -> (file: URL, at: Date, replaced: Set<URL?>)? { latest[screen.id].flatMap { Date().timeIntervalSince($0.at) < 1 ? $0 : nil } }

    func picture(on screen: NSScreen) -> URL? {
        let reported = system.picture(on: screen)?.standardizedFileURL
        if let r = recent(screen), r.replaced.contains(reported) { return r.file }
        return reported
    }
    func show(_ file: URL, on screen: NSScreen) throws {
        let file = file.standardizedFileURL, before = recent(screen)
        var replaced = (before?.replaced ?? []).union([system.picture(on: screen)?.standardizedFileURL])
        if let before { replaced.insert(before.file) }
        replaced.remove(file)
        try system.show(file, on: screen)
        latest[screen.id] = (file, Date(), replaced)
    }
}

/// The real desktop or, in a dry run, a pretend one.
@MainActor protocol DesktopSystem: AnyObject {
    func picture(on screen: NSScreen) -> URL?
    func show(_ file: URL, on screen: NSScreen) throws
}

final class RealDesktop: DesktopSystem {
    func picture(on screen: NSScreen) -> URL? { NSWorkspace.shared.desktopImageURL(for: screen) }
    func show(_ file: URL, on screen: NSScreen) throws {
        try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true, .fillColor: NSColor.black])
    }
}

/// Only remembers what it was given, and is as slow to report a change as macOS.
final class PretendDesktop: DesktopSystem {
    private(set) var pictures: [CGDirectDisplayID: URL] = [:]
    private var old: [CGDirectDisplayID: (file: URL?, until: Date)] = [:]
    func picture(on screen: NSScreen) -> URL? { if let o = old[screen.id], Date() < o.until { o.file } else { pictures[screen.id] } }
    func show(_ file: URL, on screen: NSScreen) {
        old[screen.id] = (picture(on: screen), Date(timeIntervalSinceNow: 0.25)); pictures[screen.id] = file
    }
    /// For tests: someone chooses this wallpaper in System Settings.
    func choose(_ file: URL) { old = [:]; for s in NSScreen.screens { pictures[s.id] = file } }
}

extension NSScreen {
    var id: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
}
