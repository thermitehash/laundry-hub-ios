import AppIntents
import LaundryAPI
import LaundryUI
import Store
import SwiftUI
import WidgetKit

@main
struct LaundryWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        ScanWidget()
        ScanControl()
    }
}

// MARK: Timeline

struct SummaryEntry: TimelineEntry {
    var date: Date
    var summary: WidgetSummary
}

struct SummaryProvider: TimelineProvider {
    func placeholder(in context: Context) -> SummaryEntry { SummaryEntry(date: .now, summary: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (SummaryEntry) -> Void) {
        completion(SummaryEntry(date: .now, summary: context.isPreview ? .placeholder : load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SummaryEntry>) -> Void) {
        // The app reloads timelines when counts change; refresh relative times hourly.
        completion(Timeline(entries: [SummaryEntry(date: .now, summary: load())], policy: .after(.now.addingTimeInterval(3600))))
    }

    private func load() -> WidgetSummary { WidgetSummary.load(appGroup: SharedConfig.appGroup) ?? .signedOut }
}

// MARK: Status widget (small, medium, lock screen)

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LaundryStatus", provider: SummaryProvider()) { entry in
            StatusView(summary: entry.summary)
                .containerBackground(for: .widget) { Hub.surface }
        }
        .configurationDisplayName("Laundry")
        .description("What's in the wash, drying and missing.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct StatusView: View {
    /// Bin ids are user-defined; encode them so an odd id can't crash the widget.
    static func binURL(_ id: String) -> URL {
        var components = URLComponents(string: "laundryhub://closet") ?? URLComponents()
        components.queryItems = [URLQueryItem(name: "location", value: "in_wash"), URLQueryItem(name: "bin", value: id)]
        return components.url ?? URL(fileURLWithPath: "/")
    }

    @Environment(\.widgetFamily) private var family
    let summary: WidgetSummary

    var body: some View {
        if !summary.signedIn {
            VStack(spacing: 6) {
                Image(systemName: "washer").font(.title2).foregroundStyle(Hub.accent)
                Text("Open Laundry Hub to sign in").font(.caption).multilineTextAlignment(.center)
            }
        } else {
            switch family {
            case .accessoryInline:
                Text("\(summary.inWashTotal) in wash · \(summary.drying) drying")
            case .accessoryCircular:
                Gauge(value: Double(summary.inWashTotal), in: 0...Double(max(summary.garmentCount, 1))) {
                    Image(systemName: "washer")
                } currentValueLabel: { Text("\(summary.inWashTotal)") }
                .gaugeStyle(.accessoryCircular)
                .widgetURL(URL(string: "laundryhub://closet?location=in_wash"))
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("\(summary.inWashTotal) in the wash", systemImage: "washer").font(.headline)
                    Text("\(summary.drying) drying\(summary.missing > 0 ? " · \(summary.missing) missing" : "")")
                }
                .widgetURL(URL(string: "laundryhub://closet?location=in_wash"))
            case .systemMedium:
                medium
            default:
                small
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Laundry", systemImage: "washer").font(.caption.weight(.semibold)).foregroundStyle(Hub.accent)
            Spacer(minLength: 0)
            Text("\(summary.inWashTotal)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(Hub.ink)
            Text("in the wash").font(.caption).foregroundStyle(Hub.muted)
            Spacer(minLength: 0)
            HStack {
                Label("\(summary.drying)", systemImage: "wind")
                if summary.missing > 0 { Label("\(summary.missing)", systemImage: "exclamationmark.triangle").foregroundStyle(Hub.warn) }
            }
            .font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: "laundryhub://closet?location=in_wash"))
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("In the wash").font(.caption.weight(.semibold)).foregroundStyle(Hub.accent)
                ForEach(summary.inWash.prefix(4)) { bin in
                    Link(destination: Self.binURL(bin.id)) {
                        HStack(spacing: 6) {
                            ZoneDot(bin.color, size: 10)
                            Text(bin.name).font(.caption).lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(bin.count)").font(.caption.weight(.bold)).monospacedDigit()
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Link(destination: URL(string: "laundryhub://closet?location=drying")!) {
                    VStack(alignment: .leading) {
                        Label("\(summary.drying) drying", systemImage: "wind").font(.caption.weight(.semibold))
                        if let oldest = summary.oldestDrying {
                            Text("Oldest \(oldest, style: .relative) ago").font(.caption2).foregroundStyle(Hub.muted)
                        }
                    }
                }
                Link(destination: URL(string: "laundryhub://closet?location=missing")!) {
                    Label("\(summary.missing) missing", systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(summary.missing > 0 ? Hub.warn : Hub.muted)
                }
                if let out = summary.out {
                    Label("\(out) out", systemImage: "tray").font(.caption.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Scan (lock screen widget and Control Center control)

struct ScanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LaundryScan", provider: SummaryProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "wave.3.right").font(.title2)
            }
            .widgetURL(URL(string: "laundryhub://scan"))
            .containerBackground(for: .widget) { Color.clear }
            .accessibilityLabel("Scan laundry tag")
        }
        .configurationDisplayName("Scan Laundry Tag")
        .description("Opens Laundry Hub ready to read a tag.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "LaundryScanControl") {
            ControlWidgetButton(action: ScanLaundryTagIntent()) {
                Label("Scan Laundry Tag", systemImage: "wave.3.right.circle")
            }
        }
        .displayName("Scan Laundry Tag")
        .description("Read a garment's tag with your phone.")
    }
}
