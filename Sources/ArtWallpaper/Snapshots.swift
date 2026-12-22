import SwiftUI
import WallpaperCore

/// Draws every screen to PNG files and quits, for the README and for checking the interface without clicking through it.
/// Run with ART_WALLPAPER_SNAPSHOTS=<folder>, plus ART_WALLPAPER_HOME=<folder> to use separate settings.
@MainActor enum Snapshots {
    /// Stands in for the real screen, so that pictures look the same whoever takes them.
    private(set) static var screen: ScreenSpec?

    static func take(_ model: AppModel, into folder: URL) {
        screen = ScreenSpec(width: 2560, height: 1600, top: 50, left: 0, bottom: 0, right: 0)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let window = CGSize(width: 980, height: 680)
            for dark in [false, true] {
                for pane in Pane.allCases {
                    let size = pane == .style ? CGSize(width: window.width, height: 980) : window   // tall enough to show every option
                    await save(MainWindow(pane: pane).environment(model), size, dark, folder, pane.rawValue.lowercased())
                }
                await save(MainWindow(pane: .rate, rateMode: .pairs).environment(model), window, dark, folder, "compare")
                await save(MenuPanel(open: { _ in }).environment(model), nil, dark, folder, "menu")
                if let w = model.current { await save(WorkSheet(work: w) {}.environment(model), nil, dark, folder, "sheet") }
            }
            // The current painting as wallpaper, filling the screen or hung on a wall as the settings say.
            if let w = model.current, let file = try? await model.store.wallpaper(w, screen: screen!, style: model.preferences.style) {
                try? FileManager.default.copyItem(at: file, to: folder.appendingPathComponent("wallpaper.jpg"))
            }
            NSApp.terminate(nil)
        }
    }

    private static func save(_ view: some View, _ size: CGSize?, _ dark: Bool, _ folder: URL, _ name: String) async {
        let host = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size ?? CGSize(width: ceil(host.fittingSize.width), height: ceil(host.fittingSize.height))), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.isReleasedWhenClosed = false; w.contentView = host
        w.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(1500))   // images and previews load asynchronously
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
        w.close()
    }
}
