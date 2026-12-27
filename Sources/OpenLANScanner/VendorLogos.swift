import AppKit
import OpenLANScannerCore
import SwiftUI

/// How logos and device icons look. Saved as separate defaults keys.
struct IconAppearance: Equatable {
    var showLogos = true
    var showDeviceTypes = true
    /// Draw every logo in the text color.
    var monochrome = false
    /// Switch a logo to the text color when its brand color would be hard to see.
    var adaptsToAppearance = true

    static func load(from defaults: UserDefaults) -> IconAppearance {
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        return IconAppearance(
            showLogos: flag("ols.icons.logos", true), showDeviceTypes: flag("ols.icons.types", true),
            monochrome: flag("ols.icons.monochrome", false), adaptsToAppearance: flag("ols.icons.adapt", true)
        )
    }

    func save(to defaults: UserDefaults) {
        defaults.set(showLogos, forKey: "ols.icons.logos")
        defaults.set(showDeviceTypes, forKey: "ols.icons.types")
        defaults.set(monochrome, forKey: "ols.icons.monochrome")
        defaults.set(adaptsToAppearance, forKey: "ols.icons.adapt")
    }
}

/// Draws bundled brand artwork as vectors. Each brand, size, and style is built once and reused.
@MainActor
enum VendorLogoImages {
    private struct Key: Hashable {
        var brand: String
        var width: CGFloat
        var height: CGFloat
        var monochrome: Bool
        var adapts: Bool
        var dark: Bool?
    }

    private static var cache: [Key: NSImage] = [:]

    /// A logo fitted inside `size` with its proportions kept, or nil when the artwork cannot be
    /// drawn. AppKit views leave `dark` out; SwiftUI does not tell an image which mode it is drawn
    /// for, so views there pass it. Monochrome logos are template images, so they take the color of what surrounds them.
    static func image(for brand: VendorBrand, fitting size: NSSize, appearance: IconAppearance, dark: Bool? = nil) -> NSImage? {
        let key = Key(
            brand: brand.id, width: size.width, height: size.height,
            monochrome: appearance.monochrome, adapts: appearance.adaptsToAppearance, dark: dark
        )
        if let known = cache[key] { return known }
        guard let color = NSColor(hex: brand.color), let outline = outline(brand) else { return nil }

        let scale = min(size.width / brand.bounds[2], size.height / brand.bounds[3])
        let fitted = NSSize(width: brand.bounds[2] * scale, height: brand.bounds[3] * scale)
        let adapts = appearance.adaptsToAppearance, monochrome = appearance.monochrome
        // The handler draws the outline at the size and resolution of the screen, and runs again
        // when the appearance changes, so one image suits every display in both modes.
        let image = NSImage(size: fitted, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = dark ?? (NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            let readable = !adapts || color.isReadable(onDark: isDark)
            let fill = monochrome ? NSColor.black : readable ? color : isDark ? .white : NSColor(white: 0.1, alpha: 1)
            context.scaleBy(x: rect.width / brand.bounds[2], y: rect.height / brand.bounds[3])
            context.translateBy(x: -brand.bounds[0], y: -brand.bounds[1])
            context.addPath(outline)
            context.setFillColor(fill.cgColor)
            context.fillPath()
            return true
        }
        image.isTemplate = monochrome
        image.accessibilityDescription = "\(brand.name) logo"
        cache[key] = image
        return image
    }

    /// Nil when anything in the data is unexpected, so a damaged logo is never drawn in part.
    static func outline(_ brand: VendorBrand) -> CGPath? {
        let path = CGMutablePath()
        var words = brand.path.split(separator: " ").makeIterator()
        func points(_ count: Int) -> [CGPoint]? {
            var result: [CGPoint] = []
            for _ in 0..<count {
                guard let x = words.next().flatMap({ Double($0) }), let y = words.next().flatMap({ Double($0) }) else { return nil }
                result.append(CGPoint(x: x, y: y))
            }
            return result
        }
        while let command = words.next() {
            guard command == "M" || !path.isEmpty else { return nil }
            switch command {
            case "M": guard let p = points(1) else { return nil }; path.move(to: p[0])
            case "L": guard let p = points(1) else { return nil }; path.addLine(to: p[0])
            case "C": guard let p = points(3) else { return nil }; path.addCurve(to: p[2], control1: p[0], control2: p[1])
            case "Z": path.closeSubpath()
            default: return nil
            }
        }
        return path.isEmpty ? nil : path
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }

    /// Whether the color stands out from the app's light or dark surface (WCAG contrast of 2.5 or more;
    /// the name beside a logo always carries the meaning).
    func isReadable(onDark dark: Bool) -> Bool {
        func luminance(_ color: NSColor) -> CGFloat {
            func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
        }
        let own = luminance(self), surface = luminance(NSColor(hex: dark ? "2A2B2E" : "FFFFFF")!)
        return (max(own, surface) + 0.05) / (min(own, surface) + 0.05) >= 2.5
    }
}

/// The picture for a device's manufacturer: its logo, or a symbol that says why there is none.
enum VendorMark: Equatable {
    case logo(VendorBrand)
    /// Known manufacturer without a logo that may be bundled.
    case generic
    /// The address was set by software and hides the manufacturer.
    case privateAddress
    case unknown

    /// Nil when there is no MAC address to judge by.
    init?(_ host: HostRecord) { self.init(vendor: host.vendor, macAddress: host.macAddress) }

    init?(vendor: String?, macAddress: String?) {
        if let brand = VendorBrands.shared.brand(for: vendor) { self = .logo(brand); return }
        if let vendor, !vendor.isEmpty { self = .generic; return }
        guard let label = VendorName.label(vendor: nil, macAddress: macAddress) else { return nil }
        self = label == VendorName.privateAddress ? .privateAddress : .unknown
    }

    /// For a vendor as listed in filters, where only its displayed name is known.
    init(label: String) {
        switch label {
        case VendorName.unknown: self = .unknown
        case VendorName.privateAddress: self = .privateAddress
        default: self = VendorBrands.shared.all.first { $0.name == label }.map(VendorMark.logo) ?? .generic
        }
    }

    var symbol: String {
        switch self {
        case .logo, .generic: return "building.2"
        case .privateAddress: return "hand.raised"
        case .unknown: return "questionmark.square.dashed"
        }
    }

    @MainActor
    func image(fitting size: NSSize, appearance: IconAppearance, dark: Bool? = nil) -> NSImage? {
        if case .logo(let brand) = self,
           let image = VendorLogoImages.image(for: brand, fitting: size, appearance: appearance, dark: dark) { return image }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: min(size.width, size.height) * 0.8, weight: .regular))
    }
}

struct VendorMarkView: View {
    let mark: VendorMark
    var size = NSSize(width: 26, height: 16)
    let appearance: IconAppearance
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let image = mark.image(fitting: size, appearance: appearance, dark: colorScheme == .dark) {
                Image(nsImage: image).foregroundStyle(OLSTheme.mutedText)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}
