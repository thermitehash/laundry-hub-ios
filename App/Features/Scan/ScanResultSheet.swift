import SwiftUI

/// After a known tag: photo, where it is, and the available actions as big buttons.
struct ScanResultSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let outcome: TapOutcome

    var body: some View {
        let garment = model.store.garment(outcome.garment?.id ?? "") ?? outcome.garment
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Hub.Space.s4) {
                    if let garment {
                        HStack(spacing: 14) {
                            GarmentPhoto(garment: garment).frame(width: 88, height: 88).clipShape(RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(garment.name).font(.title3.bold())
                                StateChip(garment, zoneName: garment.garmentState == .inWash ? model.store.zoneName(garment.washBin)
                                          : garment.garmentState == .drying ? model.store.zoneName(garment.dryType) : nil)
                                if garment.owner != nil { Text(model.store.personName(garment.owner)).font(.subheadline).foregroundStyle(Hub.muted) }
                            }
                        }
                        if outcome.offline {
                            Label("Offline: the move is sent when you're back online (within 10 minutes).", systemImage: "wifi.slash")
                                .font(.footnote).foregroundStyle(Hub.warn)
                        }
                        ForEach(outcome.actions) { action in
                            Button {
                                model.scanner.choose(action)
                                if !model.scanner.isScanning { dismiss() }
                            } label: {
                                Label(action.title(zones: Array(model.store.state.zones.values)), systemImage: action.symbol)
                                    .font(.title3.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 56)
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("action-\(action.id)")
                        }
                        Button {
                            model.scanner.outcome = nil
                            model.router.openGarment(garment.id)
                        } label: { Text("Details").frame(maxWidth: .infinity, minHeight: Hub.touch) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(Hub.Space.s4)
            }
            .navigationTitle("Tag \(outcome.uid)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { model.scanner.done(); dismiss() }
                }
            }
        }
    }
}
