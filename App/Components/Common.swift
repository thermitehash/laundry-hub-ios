import SwiftUI

/// A card container (radius 16, hairline border) as in the panel.
struct HubCard<Content: View>: View {
    var padding: CGFloat = Hub.Space.s4
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: Hub.radiusCard).strokeBorder(Hub.border))
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(Hub.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A filter chip with an optional count and colour dot.
struct Chip: View {
    let label: String
    var count: Int?
    var dot: [Int]?
    var hex: String?
    var isOn = false
    /// A filter chip shows ✕ when on; a choice (status) doesn't.
    var clears = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { ZoneDot(dot, size: 10) }
                if let hex { Circle().fill(Color(hexString: hex)).overlay(Circle().strokeBorder(.primary.opacity(0.2))).frame(width: 10, height: 10) }
                Text(label)
                if let count { Text("\(count)").foregroundStyle(isOn ? Hub.onAccent.opacity(0.85) : Hub.muted) }
                if isOn, clears { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .foregroundStyle(isOn ? Hub.onAccent : Hub.ink)
            .background(isOn ? Hub.accent : Hub.card, in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? .clear : Hub.borderStrong))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(label), \($0)" } ?? label)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

enum Format {
    static func ago(_ iso: String?) -> String {
        guard let date = HADate.parse(iso) else { return "never" }
        return ago(date)
    }

    static func ago(_ date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    /// "2026-11-20" or an ISO timestamp → "Nov 20, 2026"; anything else as is.
    static func day(_ text: String) -> String {
        if let date = HADate.parse(text) { return date.formatted(date: .abbreviated, time: .omitted) }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        if let date = parser.date(from: String(text.prefix(10))) { return date.formatted(date: .abbreviated, time: .omitted) }
        return text
    }

    static func money(_ amount: Double?, _ currency: String?) -> String? {
        guard let amount else { return nil }
        return amount.formatted(.currency(code: currency ?? "USD"))
    }
}
