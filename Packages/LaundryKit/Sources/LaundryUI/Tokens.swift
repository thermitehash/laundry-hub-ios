import LaundryAPI
import SwiftUI

/// Hub design tokens v1 (frontend/tokens.css), Laundry palette "Linen & Teal".
/// Dark mode uses the same hues with the accent lightened ~15 %, as the panel does.
public enum Hub {
    // Laundry palette
    public static let accent = Color(light: 0x1F6F8B, dark: 0x41859D)
    public static let accentPressed = Color(light: 0x155468, dark: 0x6AA3B7)
    public static let accentTint = Color(light: 0xE2EFF3, dark: 0x1D3640)
    public static let surface = Color(light: 0xF3F7F8, dark: 0x111618)
    public static let border = Color(light: 0xDCE6E9, dark: 0x2C3A3F)
    public static let borderStrong = Color(light: 0xC5D6DB, dark: 0x3D5058)
    public static let onAccent = Color.white
    public static let card = Color(light: 0xFFFFFF, dark: 0x1A2124)

    // Shared neutrals and status
    public static let ink = Color(light: 0x1C1B19, dark: 0xECEDEE)
    public static let muted = Color(light: 0x5C5953, dark: 0xA3A7A9)
    public static let ok = Color(light: 0x2E7D4F, dark: 0x5DB07F)
    public static let warn = Color(light: 0x9A6412, dark: 0xE0A64A)
    public static let problem = Color(light: 0xB3261E, dark: 0xF2867F)
    public static let warnTint = Color(light: 0xFBEFD9, dark: 0x3A2C13)

    // Spacing (4/8/12/16/24/32) and radii (control 12, card 16)
    public enum Space {
        public static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16, s5: CGFloat = 24, s6: CGFloat = 32
    }

    public static let radiusControl: CGFloat = 12
    public static let radiusCard: CGFloat = 16
    public static let touch: CGFloat = 44
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    init(light: UInt32, dark: UInt32) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #else
        self.init(hex: light)
        #endif
    }

    /// `#RRGGBB` (taxonomy colour swatches).
    init(hexString: String) {
        self.init(hex: UInt32(hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x9E9E9E)
    }

    /// A wash bin / dry type colour from the server (`[r, g, b]`).
    init(rgb: [Int]) {
        let c = rgb.count == 3 ? rgb : [154, 165, 168]
        self.init(.sRGB, red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255)
    }
}

/// Readable text on a server colour (WCAG relative luminance, as lib.js `onColor`).
public func textColor(on rgb: [Int]) -> Color {
    let c = rgb.count == 3 ? rgb : [154, 165, 168]
    func lin(_ v: Int) -> Double {
        let s = Double(v) / 255
        return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])
    return luminance > 0.4 ? Color(hex: 0x1C1B19) : .white
}

public func initials(_ name: String) -> String {
    let words = name.split(whereSeparator: \.isWhitespace)
    if words.count > 1, let a = words[0].first, let b = words[1].first { return "\(a)\(b)".uppercased() }
    return String(words.first?.prefix(2) ?? "?").uppercased()
}
