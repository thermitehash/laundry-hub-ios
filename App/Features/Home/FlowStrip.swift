import LaundryAPI
import LaundryUI
import SwiftUI

/// v0.3.15 progress flow (home.js `flowStrip`, design/components.md "Progress flow"):
/// Standby pile → Laundry bin → Drying → Closet for the signed-in person's own garments,
/// one row at 390 pt. Each step opens the Closet filtered to it; a step at 0 is dimmed
/// but still opens. Counts come from `LaundryStore.flowCounts`, so they move with every change.
struct FlowStrip: View {
    @Environment(AppModel.self) private var model
    let counts: FlowCounts

    var body: some View {
        HubCard(padding: 0) {
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(FlowStep.allCases.enumerated()), id: \.element) { index, step in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Hub.muted)
                            .frame(width: 14)
                            .padding(.top, 4 + 26 - 7)  // centred on the 52 pt icon
                            .accessibilityHidden(true)
                    }
                    FlowStepButton(step: step, count: counts[step],
                                   extra: step == .drying && counts.dryingPutAway > 0 ? counts.dryingPutAway : nil) {
                        model.router.drill(.flow(step, owner: model.store.meta.me))
                    }
                }
            }
            .padding(.vertical, Hub.Space.s3)
            .padding(.horizontal, Hub.Space.s2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your laundry")
        .accessibilityIdentifier("flow")
    }
}

private struct FlowStepButton: View {
    let step: FlowStep
    let count: Int
    /// Drying's "+N to put away".
    let extra: Int?
    let action: () -> Void

    private var tint: Color {
        switch step {
        case .standby: Hub.State.wearing
        case .bin: Hub.State.inWash
        case .drying: Hub.State.drying
        case .closet: Hub.State.putAway
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Hub.Space.s1) {
                ZStack(alignment: .topTrailing) {
                    Circle()
                        .fill(Hub.accentTint)
                        .frame(width: 52, height: 52)
                        .overlay {
                            Image(systemName: step.symbol)
                                .font(.system(size: 24, weight: .regular))
                                .foregroundStyle(tint)
                        }
                        .opacity(count == 0 ? 0.45 : 1)
                    Text("\(count)")
                        .font(.system(size: Hub.TypeSize.xs, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Hub.onAccent)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(count == 0 ? Hub.muted : Hub.accent, in: Capsule())
                        .overlay(Capsule().strokeBorder(Hub.card, lineWidth: 2))
                        .offset(x: 8, y: -4)
                }
                Text(step.label)
                    .font(.system(size: Hub.TypeSize.sm, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(count == 0 ? 0.45 : 1)
                if let extra {
                    Text("+\(extra) to put away")
                        .font(.system(size: Hub.TypeSize.xs))
                        .foregroundStyle(Hub.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Hub.ink)
            .frame(maxWidth: .infinity, minHeight: Hub.touch, alignment: .top)
            .padding(.vertical, Hub.Space.s1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // VoiceOver: "Laundry bin, 4 items, button".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.label)
        .accessibilityValue(valueText)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("flow-\(step.rawValue)")
    }

    private var valueText: String {
        let items = "\(count) item\(count == 1 ? "" : "s")"
        guard let extra else { return items }
        return "\(items), \(extra) to put away"
    }
}
