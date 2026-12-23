import AppKit
import AwakeAndOnlineCore
import SwiftUI

/// Quiet Signal: semantic colours, spacing and radii. Every view uses these names, never a
/// hex value. They follow the system appearance and Increase Contrast. See DESIGN.md.
public enum Brand {
    public static let background = token("Background", light: 0xF6F8F8, dark: 0x161B1E, lightHigh: 0xFFFFFF, darkHigh: 0x0B0E10)
    public static let surface = token("Surface", light: 0xFFFFFF, dark: 0x22282C, lightHigh: 0xF1F4F4, darkHigh: 0x1B2024)
    /// Fields, chips and quiet buttons.
    public static let surface2 = token("Surface2", light: 0xE5EAEB, dark: 0x343B40, lightHigh: 0xD5DCDE, darkHigh: 0x434C52)
    public static let text = token("Text", light: 0x14191C, dark: 0xF1F4F5, lightHigh: 0x000000, darkHigh: 0xFFFFFF)
    public static let text2 = token("Text2", light: 0x4F5B62, dark: 0xAFBBC2, lightHigh: 0x2C353A, darkHigh: 0xD9E1E5)
    public static let accent = Color(nsColor: .brandAccent)
    /// Behind text in the accent colour: selected rows and chips.
    public static let accentFill = token("AccentFill", light: 0xD8EFEB, dark: 0x233B38, lightHigh: 0xC4E6E0, darkHigh: 0x1D4A43)
    /// Text on a button filled with the accent.
    public static let onAccent = token("OnAccent", light: 0xFFFFFF, dark: 0x10211E, lightHigh: 0xFFFFFF, darkHigh: 0x000000)
    /// Switches have a white knob, so their fill is darker than the accent.
    public static let switchOn = token("SwitchOn", light: 0x087F72, dark: 0x238D7A, lightHigh: 0x05605A, darkHigh: 0x1B7A69)
    /// Second data series: the Mac lane and downloads.
    public static let series2 = token("Series2", light: 0x2F63C4, dark: 0x92B8FF, lightHigh: 0x1B469A, darkHigh: 0xB9D2FF)
    public static let warning = token("Warning", light: 0x9A5300, dark: 0xFFC17A, lightHigh: 0x6E3A00, darkHigh: 0xFFD6A6)
    public static let separator = token("Separator", light: 0xD9DFE1, dark: 0x343B40, lightHigh: 0x7C878D, darkHigh: 0x87939A)

    private static func token(_ name: String, light: UInt32, dark: UInt32, lightHigh: UInt32, darkHigh: UInt32) -> Color {
        Color(nsColor: .token(name, light: light, dark: dark, lightHigh: lightHigh, darkHigh: darkHigh))
    }

    public static let graphite = Color(hex: 0x17191B)
    public static let charcoal = Color(hex: 0x24282B)
    public static let softWhite = Color(hex: 0xF4F5F3)
    public static let mutedGrey = Color(hex: 0x969CA0)
    public static let signalTeal = Color(hex: 0x39C9AB)

    /// Spacing scale (points). Nothing in the UI uses other values.
    public enum Space {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    /// Corner radius of a card, and of something inside one.
    public static let radius: CGFloat = 12
    public static let innerRadius: CGFloat = 8
}

public extension NSColor {
    static let brandAccent = token("Accent", light: 0x087F72, dark: 0x73DEC5, lightHigh: 0x05605A, darkHigh: 0x9CF0DC)

    fileprivate static func token(_ name: String, light: UInt32, dark: UInt32, lightHigh: UInt32, darkHigh: UInt32) -> NSColor {
        NSColor(name: "Brand" + name) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: NSColor(hex: dark)
            case .accessibilityHighContrastDarkAqua: NSColor(hex: darkHigh)
            case .accessibilityHighContrastAqua: NSColor(hex: lightHigh)
            default: NSColor(hex: light)
            }
        }
    }

    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

// MARK: - Brand mark

/// The brand symbol: two open, offset concentric arcs and one signal dot.
/// Pure geometry in a unit square (y down), so the app icon, menu bar
/// template, header mark and SVG are drawn from the same numbers.
public enum BrandMark {
    public enum Variant: Sendable { case running, stopped, paused, problem }

    // Angles are clockwise from 3 o'clock in y-down coordinates, so 270° is 12 o'clock.
    static let center = CGPoint(x: 0.53, y: 0.5)
    static let outer = (radius: 0.38, from: 112.0, to: 312.0)  // gap faces the lower right
    static let inner = (radius: 0.20, from: 68.0, to: 288.0)   // gap faces right: offset from the outer gap
    static let stroke = 0.1
    static let dot = (offset: 0.235, radius: 0.088)

    /// Arcs as one path of two open, round-capped strokes.
    public static func arcs(in rect: CGRect) -> CGPath {
        let t = transform(rect)
        let path = CGMutablePath()
        for arc in [outer, inner] {
            // Start each arc as its own subpath, so the two arcs never join.
            let start: CGFloat = rad(arc.from)
            path.move(to: CGPoint(x: center.x + arc.radius * CoreGraphics.cos(start), y: center.y + arc.radius * CoreGraphics.sin(start)),
                      transform: t)
            path.addArc(center: center, radius: arc.radius, startAngle: rad(arc.from), endAngle: rad(arc.to),
                        clockwise: false, transform: t)
        }
        return path.copy(strokingWithWidth: stroke * scale(rect), lineCap: .round, lineJoin: .round, miterLimit: 4)
    }

    /// Centre and radius of the signal dot.
    public static func dot(in rect: CGRect) -> (center: CGPoint, radius: CGFloat) {
        (CGPoint(x: center.x + dot.offset, y: center.y).applying(transform(rect)), dot.radius * scale(rect))
    }

    /// The dot (filled when running), a ring (stopped) or two bars (paused).
    public static func indicator(_ variant: Variant, in rect: CGRect) -> CGPath {
        let (c, r) = dot(in: rect)
        switch variant {
        case .running:
            return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        case .stopped:
            let ring = CGPath(ellipseIn: CGRect(x: c.x - r * 0.8, y: c.y - r * 0.8, width: 1.6 * r, height: 1.6 * r), transform: nil)
            return ring.copy(strokingWithWidth: r * 0.55, lineCap: .round, lineJoin: .round, miterLimit: 4)
        case .paused:
            let path = CGMutablePath()
            let w = r * 0.62, h = r * 2.1, gap = r * 0.55
            for x in [c.x - gap / 2 - w, c.x + gap / 2] {
                path.addRoundedRect(in: CGRect(x: x, y: c.y - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2)
            }
            return path
        case .problem:
            // An exclamation mark: a bar over a dot.
            let path = CGMutablePath(), w = r * 0.8
            path.addRoundedRect(in: CGRect(x: c.x - w / 2, y: c.y - r * 1.7, width: w, height: r * 2.1), cornerWidth: w / 2, cornerHeight: w / 2)
            path.addEllipse(in: CGRect(x: c.x - w / 2, y: c.y + r * 0.9, width: w, height: w))
            return path
        }
    }

    /// Unit square fitted (centred, aspect kept) into `rect`.
    static func transform(_ rect: CGRect) -> CGAffineTransform {
        let s = scale(rect)
        return CGAffineTransform(translationX: rect.midX - s / 2, y: rect.midY - s / 2).scaledBy(x: s, y: s)
    }

    static func scale(_ rect: CGRect) -> CGFloat { min(rect.width, rect.height) }
    static func rad(_ degrees: Double) -> CGFloat { degrees * .pi / 180 }

    /// Monochrome template for the menu bar: the state is carried by shape
    /// (ring, dot, bars), not colour, and nothing animates.
    @MainActor
    public static func menuBarImage(_ variant: Variant) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
            ctx.addPath(arcs(in: rect))
            ctx.addPath(indicator(variant, in: rect))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Awake & Online"
        return image
    }
}

public extension BrandMark.Variant {
    init(_ state: SessionState) {
        switch state {
        case .stopped: self = .stopped
        case .running: self = .running
        case .suspended: self = .paused
        }
    }

    /// The menu bar icon; a problem is shown only if the user wants that.
    @MainActor
    init(_ controller: SessionController) {
        let isProblem = controller.settings.menuBarShowsProblems && controller.state == .running && controller.connectivity == .unreachable
        self = isProblem ? .problem : Self(controller.state)
    }
}

/// The mark as a SwiftUI view: arcs in the primary colour, dot in the accent.
public struct BrandMarkView: View {
    var variant: BrandMark.Variant = .running
    var arcColor: Color = .primary
    var dotColor: Color = Brand.accent

    public init(variant: BrandMark.Variant = .running, arcColor: Color = .primary, dotColor: Color = Brand.accent) {
        self.variant = variant
        self.arcColor = arcColor
        self.dotColor = dotColor
    }

    public var body: some View {
        ZStack {
            PathShape { BrandMark.arcs(in: $0) }.fill(arcColor)
            PathShape { BrandMark.indicator(variant, in: $0) }.fill(dotColor)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct PathShape: Shape {
    let make: @Sendable (CGRect) -> CGPath
    func path(in rect: CGRect) -> Path { Path(make(rect)) }
}

// MARK: - App icon

/// The application icon, drawn from the brand mark: Soft White arcs and a
/// Signal Teal dot on a graphite tile, on Apple's 1024-point icon grid
/// (824-point tile with continuous corners, soft drop shadow). No text.
public enum AppIcon {
    @MainActor
    public static func image(size: CGFloat = 1024) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: ctx, size: bounds.width)
            return true
        }
    }

    /// Draws into a y-down context of `size` × `size` points.
    public static func draw(in ctx: CGContext, size: CGFloat) {
        let k = size / 1024
        let tile = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
        let shape = RoundedRectangle(cornerRadius: 185 * k, style: .continuous).path(in: tile).cgPath

        // Drop shadow (y-down context: positive y offset points down).
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 12 * k), blur: 28 * k,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(shape)
        ctx.setFillColor(NSColor(hex: 0x17191B).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Graphite tile: Charcoal at the top to Graphite at the bottom.
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        let colors = [NSColor(hex: 0x2B3034).cgColor, NSColor(hex: 0x17191B).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: tile.maxY), options: [])
        }
        ctx.restoreGState()

        // Hairline edge so the tile holds its shape on dark backgrounds.
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
        ctx.setLineWidth(2 * k)
        ctx.strokePath()
        ctx.restoreGState()

        let mark = tile.insetBy(dx: tile.width * 0.16, dy: tile.height * 0.16)
        ctx.addPath(BrandMark.arcs(in: mark))
        ctx.setFillColor(NSColor(hex: 0xF4F5F3).cgColor)
        ctx.fillPath()
        ctx.addPath(BrandMark.indicator(.running, in: mark))
        ctx.setFillColor(NSColor(hex: 0x39C9AB).cgColor)
        ctx.fillPath()
    }
}

/// The app icon as a view (used where no bundle icon exists, e.g. `swift run`).
public struct AppIconArtwork: View {
    public init() {}
    public var body: some View {
        Image(nsImage: AppIcon.image(size: 256)).resizable().accessibilityHidden(true)
    }
}
