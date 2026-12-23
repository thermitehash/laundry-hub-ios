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
                                // 1.18: the chip below already says "Wearing" / "Out" (it showed twice), except when missing.
                                HStack { Text(garment.name).font(.title3.bold()); if garment.missing { OutBadge(garment: garment) } }
                                StateChip(garment, zoneName: garment.garmentState == .inWash ? model.store.zoneName(garment.washBin)
                                          : garment.garmentState == .drying ? model.store.zoneName(garment.dryType) : nil)
                                if garment.owner != nil { Text(model.store.personName(garment.owner)).font(.subheadline).foregroundStyle(Hub.muted) }
                            }
                        }
                        if outcome.offline {
                            Label("Offline: the move is sent when you're back online (within 10 minutes).", systemImage: "wifi.slash")
                                .font(.footnote).foregroundStyle(Hub.warn)
                        }
                        // v0.3.7: while care is a suggestion, every bin is offered: the one picked is the answer.
                        if garment.v3.careToConfirm, model.permissions.hasCareSuggest, !garment.v3.careDone.washBin {
                            Label("Suggested: \(model.careLabel(garment)). Pick the bin it goes in; Laundry Hub remembers it.",
                                  systemImage: "sparkles")
                                .font(.footnote).foregroundStyle(Hub.muted)
                                .accessibilityIdentifier("scan-care-hint")
                        }
                        ForEach(outcome.actions.filter { !$0.isWearAction }) { action in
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
                        // v0.3.0: the phone-tap answer's wear actions.
                        let wear = outcome.actions.filter(\.isWearAction)
                        if !wear.isEmpty {
                            SectionLabel("Wearing it?")
                            FlowLayout {
                                ForEach(wear) { action in
                                    Button {
                                        model.scanner.choose(action)
                                        if !model.scanner.isScanning { dismiss() }
                                    } label: {
                                        Label(action.title(zones: []), systemImage: action.symbol).frame(minHeight: Hub.touch)
                                    }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("action-\(action.id)")
                                }
                            }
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
