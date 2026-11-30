import SwiftUI

/// The fit question (detail.js `fitCard`): the server's neutral text, five equal
/// buttons, then Skip / Pause 30 days. The optional follow-up asks length and
/// look & feel. Wording never mentions weight or bodies.
struct FitCard: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    @State private var length: Int?
    @State private var look: Int?

    static let tightness: [(Int, String)] = [(-2, "Tight"), (-1, "Snug"), (0, "Just right"), (1, "Loose"), (2, "Baggy")]
    static let lengths: [(Int, String)] = [(-2, "Short"), (-1, "A bit short"), (0, "Just right"), (1, "A bit long"), (2, "Long")]

    /// The tightness buttons in rows of `perRow`, all the same width (at least 76 pt).
    private func tightnessRows(perRow: Int) -> some View {
        let rows = stride(from: 0, to: Self.tightness.count, by: perRow).map { Array(Self.tightness[$0..<min($0 + perRow, Self.tightness.count)]) }
        return Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                GridRow {
                    ForEach(rows[index], id: \.0) { value, label in
                        Button { model.fitAnswer(garment, tightness: value) } label: {
                            Text(label).frame(minWidth: 76, maxWidth: .infinity).multilineTextAlignment(.center)
                        }
                        .buttonStyle(.small)
                        .accessibilityIdentifier("fit-\(value)")
                    }
                }
            }
        }
    }

    var body: some View {
        if let q = garment.v3.fitQuestion, model.permissions.canAnswerFit(garment) {
            HubCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(q.isDetails ? "A bit more about the \(garment.name)? (optional)" : q.text)
                        .font(.headline)
                        .accessibilityIdentifier("fit-question")
                    if q.isStillFits {
                        HStack {
                            Button("Yes") { model.fitAnswer(garment, stillFits: true) }.buttonStyle(.small)
                            Button("No") { model.fitAnswer(garment, stillFits: false) }.buttonStyle(.small)
                        }
                    } else if q.isDetails {
                        Text((q.lengthLabel ?? "length").capitalized).font(.subheadline).foregroundStyle(Hub.muted)
                        segmented(Self.lengths, selection: $length, id: "fit-length")
                        Text("Look & feel (1–5)").font(.subheadline).foregroundStyle(Hub.muted)
                        segmented((1...5).map { ($0, "\($0)") }, selection: $look, id: "fit-look")
                    } else {
                        // Five equal buttons, wrapping like the panel's grid: one row when they fit, else
                        // 3 + 2. Not a LazyVGrid: a lazy grid only builds the rows on screen, so a half-scrolled
                        // card had buttons that didn't exist (a flaky UI test; VoiceOver lost them too).
                        ViewThatFits(in: .horizontal) {
                            tightnessRows(perRow: 5)
                            tightnessRows(perRow: 3)
                        }
                    }
                    HStack(spacing: 20) {
                        if q.isDetails {
                            Button("Done") {
                                if length == nil, look == nil { model.fitSkip(garment) } else {
                                    model.fitAnswer(garment, length: length, look: look)
                                }
                            }
                            .accessibilityIdentifier("fit-done")
                        } else {
                            Button("Skip") { model.fitSkip(garment) }.accessibilityIdentifier("fit-skip")
                        }
                        Button("Pause 30 days") { model.fitPause(owner: garment.owner) }
                            .accessibilityIdentifier("fit-pause")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Hub.accent)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("fit-card")
        }
    }

    private func segmented(_ steps: [(Int, String)], selection: Binding<Int?>, id: String) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(steps, id: \.0) { value, label in
                let on = selection.wrappedValue == value
                Button { selection.wrappedValue = on ? nil : value } label: {
                    Text(label).font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .foregroundStyle(on ? Hub.onAccent : Hub.accent)
                        .background(on ? Hub.accent : Hub.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? .clear : Hub.borderStrong))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(id)-\(value)")
            }
        }
    }
}

/// After two extreme ratings: a suggestion only, never automatic (detail.js `retireCard`).
struct RetireCard: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    var showOpen = true

    var body: some View {
        if garment.v3.retireSuggested, model.permissions.canAnswerFit(garment) {
            HubCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Time to retire the \(garment.name)?").font(.headline)
                    Text("The last two fit checks weren't great. Nothing changes unless you decide.")
                        .font(.subheadline).foregroundStyle(Hub.muted)
                    HStack {
                        if showOpen { Button("Open") { model.router.openGarment(garment.id) }.buttonStyle(.small) }
                        Button("Keep it") { model.retireDismiss(garment) }.buttonStyle(.small)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("retire-card")
        }
    }
}

/// "Fit 82 / 100" only when that person turned on Show fit scores (the server
/// leaves `fit` out otherwise), and the shrinkage hint.
struct FitScoreRow: View {
    let garment: Garment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let fit = garment.v3.fit {
                HStack {
                    Text("Fit").foregroundStyle(Hub.muted)
                    Spacer()
                    Text("\(fit.score) / 100\(fit.confidence < 0.5 ? " · needs a check" : "")")
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("fit-score")
            }
            if garment.v3.fitHints.contains("shrinkage") {
                Text("Shorter after a few washes? Try a cooler wash and air drying.")
                    .font(.footnote).foregroundStyle(Hub.muted)
            }
        }
    }
}
