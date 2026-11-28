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

    public var body: some View {
        Circle().fill(Color(rgb: color))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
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

    var label: String {
        if garment.missing { return "Missing" }
        switch garment.garmentState {
        case .putAway: return garment.location == nil && !garment.isTagged ? "Clean" : Station.label(garment.location)
        case .inWash: return zoneName.map { "In wash · \($0)" } ?? "In wash"
        case .drying: return zoneName.map { "Drying · \($0)" } ?? "Drying"
        case .new: return "Not placed"
        }
    }

    var symbol: String {
        if garment.missing { return "exclamationmark.triangle.fill" }
        switch garment.garmentState {
        case .putAway: return garment.location == nil && !garment.isTagged ? "sparkles" : "cabinet"
        case .inWash: return "washer"
        case .drying: return "wind"
        case .new: return "tag"
        }
    }

    public var body: some View {
        Label(label, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(garment.missing ? Hub.warn : Hub.accent)
            .background(garment.missing ? Hub.warnTint : Hub.accentTint, in: Capsule())
            .accessibilityLabel("Location: \(label)")
    }
}
