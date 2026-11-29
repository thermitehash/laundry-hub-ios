import SwiftUI

/// "Needs Laundry Hub 0.3.x" in place of a feature the server doesn't list.
struct NeedsLaundryHubNote: View {
    @Environment(AppModel.self) private var model
    let feature: String
    let capability: String

    var body: some View {
        Label("\(feature) · \(model.needsNote(capability))", systemImage: "info.circle")
            .font(.footnote).foregroundStyle(Hub.muted)
            .accessibilityIdentifier("needs-\(capability)")
    }
}

/// The panel's small round-rect button (`btn small`).
struct SmallButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: Hub.touch)
            .foregroundStyle(prominent ? Hub.onAccent : Hub.accent)
            .background(prominent ? (configuration.isPressed ? Hub.accentPressed : Hub.accent) : Hub.card,
                        in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? .clear : Hub.borderStrong))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

extension ButtonStyle where Self == SmallButtonStyle {
    static var small: SmallButtonStyle { SmallButtonStyle() }
    static var smallProminent: SmallButtonStyle { SmallButtonStyle(prominent: true) }
}

/// A static pill ("Wildcard", "Pairs with", reason labels).
struct TagPill: View {
    let text: String
    var tint: Color = Hub.accent
    var filled = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(filled ? Hub.onAccent : tint)
            .background(filled ? tint : tint.opacity(0.12), in: Capsule())
    }
}

/// Toggle chips for try-on reasons (max 5, as the server allows).
struct ReasonChips: View {
    let reasons: [String]
    @Binding var selected: [String]
    var onChange: (([String]) -> Void)?

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(reasons, id: \.self) { reason in
                let on = selected.contains(reason)
                Button {
                    var next = selected
                    if on { next.removeAll { $0 == reason } } else if next.count < 5 { next.append(reason) }
                    selected = next
                    onChange?(next)
                } label: {
                    Text(TryOn.reasonLabel(reason))
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10).frame(minHeight: 32)
                        .foregroundStyle(on ? Hub.onAccent : Hub.ink)
                        .background(on ? Hub.accent : Hub.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? .clear : Hub.borderStrong))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("reason-\(reason)")
            }
        }
    }
}

/// "Wearing" / "Out" badge on cards and the garment header (components.md).
struct OutBadge: View {
    let garment: Garment

    var body: some View {
        if let label = garment.outLabel {
            Label(label, systemImage: Hub.Icon.wearing)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Hub.State.wearing.opacity(0.14), in: Capsule())
                .foregroundStyle(Hub.State.wearing)
                .accessibilityLabel(label)
                .accessibilityIdentifier("out-badge")
        }
    }
}

/// "Wearing since 2 hours ago" with Back to closet / To laundry (detail.js `out`).
struct OutRow: View {
    @Environment(AppModel.self) private var model
    let garment: Garment

    var body: some View {
        if garment.isOut {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(garment.v3.out?.pile == true ? "Out (could wear again)" : "Wearing") since \(Format.ago(garment.outSinceText))")
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("out-since")
                if model.permissions.canPileAction(garment) {
                    HStack {
                        Button("Back to closet") { model.pileAction(garment, "closet") }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("pile-closet")
                        Button("To laundry") { model.pileAction(garment, "laundry") }
                            .buttonStyle(.small)
                            .accessibilityIdentifier("pile-laundry")
                    }
                }
            }
        }
    }
}

extension Garment {
    /// detail.js wear line: "Worn 3 times · last 2 days ago · $4.50 a wear · washed 2×".
    func wearLine(currency: String?) -> String {
        var parts = [wearCount == 0 ? "Not worn yet"
            : "Worn \(wearCount) time\(wearCount == 1 ? "" : "s")\(lastWorn.map { " · last \(Format.ago($0))" } ?? "")"]
        if let cpw = Format.money(v3.costPerWear, purchase?.currency ?? currency) { parts.append("\(cpw) a wear") }
        if v3.washCount > 0 { parts.append("washed \(v3.washCount)×") }
        return parts.joined(separator: " · ")
    }
}
