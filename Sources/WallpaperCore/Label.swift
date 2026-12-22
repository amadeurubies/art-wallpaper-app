import AppKit
import CoreText

public enum LabelFont {
    /// Names for the system typefaces, which have no public family name.
    public static let systemSerif = "system-serif", systemSans = "system-sans", systemRounded = "system-rounded"

    /// Offered first in Settings. Every other installed family is listed after these.
    public static let suggested: [(id: String, name: String)] = [
        ("EB Garamond", "EB Garamond"), (systemSerif, "New York"), ("Baskerville", "Baskerville"), ("Hoefler Text", "Hoefler Text"),
        ("Didot", "Didot"), ("Optima", "Optima"), ("Gill Sans", "Gill Sans"), ("Futura", "Futura"), ("Avenir Next", "Avenir Next"),
        ("Helvetica Neue", "Helvetica Neue"), (systemSans, "San Francisco"), (systemRounded, "San Francisco Rounded"), ("American Typewriter", "American Typewriter"),
    ]

    public static func registerBundled() {
        for url in BundledFiles.fonts { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }

    public static func make(_ family: String, size: Double, italic: Bool = false, medium: Bool = false) -> NSFont {
        let weight: NSFont.Weight = medium ? .medium : .regular
        var font: NSFont?
        if let design: NSFontDescriptor.SystemDesign = [systemSerif: .serif, systemSans: .default, systemRounded: .rounded][family] {
            font = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) }
        } else {
            font = NSFontManager.shared.font(withFamily: family, traits: [], weight: medium ? 6 : 5, size: size)
        }
        let base = font ?? NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }

    static func hasSmallCaps(_ font: NSFont) -> Bool {
        let features = CTFontCopyFeatures(font as CTFont) as? [[String: Any]] ?? []
        return features.contains { ($0[kCTFontFeatureTypeIdentifierKey as String] as? Int) == kLowerCaseType
            && (($0[kCTFontFeatureTypeSelectorsKey as String] as? [[String: Any]]) ?? []).contains { ($0[kCTFontFeatureSelectorIdentifierKey as String] as? Int) == kLowerCaseSmallCapsSelector } }
    }
}

/// The museum label: title, original title, artist and dates, then date · medium · museum.
struct Label {
    let text: NSAttributedString
    private let setter: CTFramesetter

    init?(_ w: Artwork, style: Style, unit u: Double, ink: RGB) {
        guard style.showLabel else { return nil }
        let k = u * style.labelScale, size = 22 * k
        let align: NSTextAlignment = switch style.position { case .bottomLeft, .topLeft: .left; case .bottomCentre: .center; case .bottomRight, .topRight: .right }
        let strong = NSColor(cgColor: ink.cg(alpha: 0.94))!, muted = NSColor(cgColor: ink.cg(alpha: 0.72))!
        let out = NSMutableAttributedString()

        func line(before: Double, lineHeight: Double, _ runs: [(String, NSFont, NSColor, Double)]) {
            let runs = runs.filter { !$0.0.isEmpty }
            guard !runs.isEmpty else { return }
            let p = NSMutableParagraphStyle(); p.alignment = align; p.lineBreakMode = .byWordWrapping
            p.lineHeightMultiple = lineHeight; p.paragraphSpacingBefore = out.length == 0 ? 0 : before * k
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: runs[0].1, .paragraphStyle: p])) }
            for (string, font, colour, tracking) in runs {
                out.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour, .kern: tracking, .paragraphStyle: p]))
            }
        }

        line(before: 0, lineHeight: 0.98, [(w.title, LabelFont.make(style.font, size: size, italic: style.italicTitle), strong, 0)])
        if style.showOriginalTitle, let o = w.originalTitle, o != w.title {
            line(before: 0, lineHeight: 1, [(o, LabelFont.make(style.font, size: size * 0.66, italic: style.italicTitle), muted, 0)])
        }
        var who: [(String, NSFont, NSColor, Double)] = []
        if style.showArtist {
            let plain = LabelFont.make(style.font, size: 15 * k, medium: true)
            if style.smallCaps, LabelFont.hasSmallCaps(plain) {
                let caps = plain.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kLowerCaseType, .selectorIdentifier: kLowerCaseSmallCapsSelector]]])
                who.append((w.artist.lowercased(), NSFont(descriptor: caps, size: 15 * k) ?? plain, strong, 0.06 * 15 * k))
            } else if style.smallCaps {
                who.append((w.artist.uppercased(), LabelFont.make(style.font, size: 11.5 * k, medium: true), strong, 0.07 * 11.5 * k))
            } else { who.append((w.artist, plain, strong, 0)) }
        }
        if style.showLife, let life = w.life, !life.isEmpty {
            who.append(((who.isEmpty ? "" : "  ") + life, LabelFont.make(style.font, size: size * 0.62), muted, 0))
        }
        line(before: 4, lineHeight: 1, who)
        let medium = w.medium.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let facts = [style.showDate ? w.date : nil, style.showMedium ? medium : nil, style.showMuseum ? w.museum : nil].compactMap { $0 }.filter { !$0.isEmpty }
        line(before: 2, lineHeight: 1, [(facts.joined(separator: " · "), LabelFont.make(style.font, size: size * 0.58), muted, 0)])

        text = out
        setter = CTFramesetterCreateWithAttributedString(out)
    }

    func size(maxWidth: Double) -> CGSize {
        let s = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: max(1, maxWidth), height: .greatestFiniteMagnitude), nil)
        return CGSize(width: s.width.rounded(.up) + 1, height: s.height.rounded(.up) + 1)
    }

    /// `rect` has its origin at the bottom left, as in the context.
    func draw(in ctx: CGContext, rect: CGRect) {
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect.insetBy(dx: 0, dy: -4), transform: nil), nil), ctx)
    }
}
