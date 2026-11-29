import LaundryAPI
import SwiftUI

/// A bin colour dot with a hairline so white bins stay visible.
public struct ZoneDot: View {
    let color: [Int]
    let size: CGFloat

    public init(_ color: [Int], size: CGFloat = 12) {
        self.color = color
        self.size = size
    }

    /// panel.css `.swatch.pale`: only white-ish swatches (luma > 225) get an outline.
    public static func isPale(_ color: [Int]) -> Bool {
        guard color.count >= 3 else { return true }
        return 0.299 * Double(color[0]) + 0.587 * Double(color[1]) + 0.114 * Double(color[2]) > 225
    }

    public var body: some View {
        Circle().fill(Color(rgb: color))
            .overlay {
                if Self.isPale(color) { Circle().strokeBorder(Hub.borderStrong, lineWidth: 1) }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The panel's fallback when a garment has no photo: initials on the bin colour.
public struct InitialsTile: View {
    let name: String
    let color: [Int]

    public init(name: String, color: [Int]) {
        self.name = name
        self.color = color
    }

    public var body: some View {
        ZStack {
            Color(rgb: color)
            Text(initials(name))
                .font(.title2.weight(.semibold))
                .foregroundStyle(textColor(on: color))
        }
        .accessibilityHidden(true)
    }
}

/// Where a garment is, as a coloured capsule (status colours from tokens.css).
public struct StateChip: View {
    let garment: Garment
    let zoneName: String?

    public init(_ garment: Garment, zoneName: String? = nil) {
        self.garment = garment
        self.zoneName = zoneName
    }

    /// components.md "Status badge": In Closet 1, In wash · Darks, Drying · Hang rod, Wearing, Out, Missing.
    var label: String {
        if garment.missing { return "Missing" }
        switch garment.garmentState {
        case .putAway: return garment.location == nil && !garment.isTagged ? "Clean" : Station.label(garment.location)
        case .inWash: return zoneName.map { "In wash · \($0)" } ?? "In wash"
        case .drying: return zoneName.map { "Drying · \($0)" } ?? "Drying"
        case .new: return "Not placed"
        case .wearing: return garment.outLabel ?? "Wearing"
        }
    }

    var symbol: String {
        if garment.missing { return "exclamationmark.triangle.fill" }
        switch garment.garmentState {
        case .putAway: return garment.location == nil && !garment.isTagged ? Hub.Icon.sparkle : Hub.Icon.wardrobe
        case .inWash: return Hub.Icon.wash
        case .drying: return Hub.Icon.drying
        case .new: return Hub.Icon.tag
        case .wearing: return Hub.Icon.wearing
        }
    }

    /// The state colour from tokens.json (`state.*`).
    var color: Color {
        if garment.missing { return Hub.State.missing }
        switch garment.garmentState {
        case .putAway: return Hub.State.putAway
        case .inWash: return Hub.State.inWash
        case .drying: return Hub.State.drying
        case .new: return Hub.State.new
        case .wearing: return Hub.State.wearing
        }
    }

    public var body: some View {
        Label(label, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .accessibilityLabel("Location: \(label)")
    }
}
