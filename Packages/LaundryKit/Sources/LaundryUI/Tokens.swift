import LaundryAPI
import SwiftUI

// The `Hub` constants (colours, state colours, type, spacing, radii, shadows,
// touch size, icons) are generated from the server's design/tokens.json into
// Tokens.generated.swift by scripts/gen_tokens.py. This file has the helpers.

/// A shadow from tokens.json (`x y blur rgba(...)`).
public struct ShadowToken: Sendable {
    public let x: CGFloat
    public let y: CGFloat
    public let radius: CGFloat
    public let color: UInt32
    public let opacity: Double

    public init(x: CGFloat, y: CGFloat, radius: CGFloat, color: UInt32, opacity: Double) {
        self.x = x
        self.y = y
        self.radius = radius
        self.color = color
        self.opacity = opacity
    }
}

public extension View {
    /// Applies a token shadow (CSS blur is roughly twice SwiftUI's radius).
    func hubShadow(_ token: ShadowToken) -> some View {
        shadow(color: Color(hex: token.color, opacity: token.opacity), radius: token.radius / 2, x: token.x, y: token.y)
    }
}

public extension Font {
    /// A token type size that still follows Dynamic Type.
    static func hub(_ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: size, weight: weight).leading(.standard)
    }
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
