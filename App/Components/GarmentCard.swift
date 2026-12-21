import SwiftUI

/// A grid card: photo, where it is, name, owner and bin.
struct GarmentCard: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    var selecting = false
    var selected = false

    var whereText: String {
        if garment.missing { return "Missing" }
        if let out = garment.outLabel { return out }  // v0.3.0: "Wearing" / "Out"
        if !garment.isActive, let life = Lifecycle(rawValue: garment.lifecycle) { return life.label }
        if garment.garmentState == .putAway, Station.isCloset(garment.location) { return garment.placeLabel }  // v0.3.19
        if garment.locationKey == .clean { return "Clean" }  // untagged, put away
        if garment.locationKey == .toPutAway { return LocationKey.toPutAway.label }  // v0.3.8: after a load
        return garment.garmentState == .putAway ? Station.label(garment.location) : garment.locationKey.label
    }

    var body: some View {
        let bin = model.store.zone(garment.washBin)
        VStack(alignment: .leading, spacing: 0) {
            GarmentPhoto(garment: garment)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Text(whereText)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(garment.missing ? Hub.warn : Hub.ink)
                        .background(garment.missing ? Hub.warnTint : Hub.card.opacity(0.92), in: Capsule())
                        .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selected ? Hub.accent : .white)
                            .shadow(radius: 2)
                            .padding(8)
                    } else if !garment.isTagged, model.permissions.hasUntagged {
                        Image(systemName: "tag.slash.fill")
                            .font(.caption.weight(.bold))
                            .padding(6)
                            .background(Hub.warnTint, in: Circle())
                            .foregroundStyle(Hub.warn)
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(garment.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if model.permissions.hasCareSuggest { ConfirmCareBadge(garment: garment) }
                HStack(spacing: 6) {
                    if garment.owner != nil {
                        Text(initials(model.store.personName(garment.owner)))
                            .font(.caption2.weight(.bold))
                            .frame(width: 22, height: 22)
                            .background(Hub.accentTint, in: Circle())
                            .foregroundStyle(Hub.accent)
                    }
                    ZoneDot(bin?.color ?? [154, 165, 168], size: 9)
                    Text(bin?.name ?? "—").font(.caption).foregroundStyle(Hub.muted).lineLimit(1)
                }
            }
            .padding(10)
        }
        .background(Hub.card)
        .clipShape(RoundedRectangle(cornerRadius: Hub.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: Hub.radiusCard).strokeBorder(selected ? Hub.accent : Hub.border, lineWidth: selected ? 2 : 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(garment.name), \(whereText)\(garment.owner != nil ? ", \(model.store.personName(garment.owner))" : "")\(garment.isTagged || !model.permissions.hasUntagged ? "" : ", no tag")\(garment.v3.careToConfirm && model.permissions.hasCareSuggest ? ", confirm care" : "")")
        .accessibilityAddTraits(selecting && selected ? [.isSelected, .isButton] : .isButton)
    }
}
