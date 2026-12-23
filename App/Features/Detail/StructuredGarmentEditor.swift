import LaundryAPI
import SwiftUI

/// 1.18 (Laundry Hub 0.3.29 `garment_structured`): the garment page's Edit opens the
/// purchase review's pickers (kind, size, colors and shades, pattern, materials and
/// blend, Fit & shape, care symbols), filled with what the garment has saved. Home
/// Assistant saves only the sections that changed, so nothing unseen can be wiped.
struct StructuredGarmentEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let garment: Garment
    @State private var state: PurchaseReviewState
    private let start: StructuredValues

    init(garment: Garment) {
        self.garment = garment
        let values = garment.v3.structured ?? StructuredValues()
        start = values
        _state = State(initialValue: PurchaseReviewState(garment: garment.id, values: values))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Hub.Space.s3) {
                Text("The same pickers as the purchase review. Only what you change is saved.")
                    .font(.footnote).foregroundStyle(Hub.muted)
                if let vocab = model.store.meta.reviewVocabulary {
                    HubCard {
                        StructuredDetails(state: $state, vocab: vocab, options: ReviewOptions(),
                                          onToast: { model.showToast($0) })
                    }
                    if model.permissions.hasCareSymbols {
                        HubCard { CareSymbolPicker(state: $state, vocab: vocab) }
                    }
                }
                if !state.blendIsValid {
                    Text("Blend percentages must add up to 100%.")
                        .font(.footnote).foregroundStyle(Hub.warn)
                        .accessibilityIdentifier("garment-structured-blend")
                }
            }
            .padding(Hub.Space.s4)
        }
        .background(Hub.surface)
        .navigationTitle("Details")
        .accessibilityIdentifier("garment-structured")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(!state.blendIsValid)
                    .accessibilityIdentifier("garment-structured-save")
            }
        }
    }

    private func save() {
        let values = state.structured ?? StructuredValues()
        if values != start {
            model.perform(.garmentStructured(garment.id, values, blend: state.blend), label: "your edit to \(garment.name)")
        }
        dismiss()
    }
}
