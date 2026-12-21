import PhotosUI
import SwiftUI

/// 1.11 (Laundry Hub 0.3.18 `structured_review`): the review's pickers, the
/// panel's review.js. Kind of item, size by the way the item is sized, up to
/// three colors (shades, pattern, a photo or live camera match), materials with
/// an optional blend, and optional Fit & shape. Every choice comes from the
/// server's `review_vocabulary`; nothing is free text except a size "as printed".
struct StructuredDetails: View {
    @Binding var state: PurchaseReviewState
    let vocab: ReviewVocabulary
    let options: ReviewOptions
    /// "Read the email again" (admins, purchase emails connected, color and size missing).
    var showReread = false
    var rereading = false
    var onReread: () -> Void = {}
    var onToast: (String) -> Void = { _ in }

    @State private var photo: PhotosPickerItem?
    @State private var camera = false
    @State private var shapeOpen = false

    private var values: StructuredValues { state.structured ?? StructuredValues() }
    private var kind: ReviewKind? { vocab.kind(values.kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showReread { rereadRow }
            suggestions
            kindSection
            sizeSection
            colorSection
            materialSection
            if let kind, !kind.shape.isEmpty { shapeSection(kind) }
        }
        .sheet(isPresented: $camera) {
            ColorCameraSheet(vocab: vocab) { match in use(match) }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let rgb = ColorSampler.average(data),
                      let match = vocab.nearestColor(red: rgb.red, green: rgb.green, blue: rgb.blue) else {
                    onToast("Couldn't read a color from that photo")
                    return
                }
                use(match)
            }
        }
    }

    // MARK: Sections

    private var rereadRow: some View {
        HStack(spacing: 8) {
            Text("The email's color and size didn't come through.")
                .font(.footnote).foregroundStyle(Hub.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(rereading ? "Reading…" : "Read the email again", action: onReread)
                .buttonStyle(.bordered)
                .disabled(rereading)
                .accessibilityIdentifier("review-reread")
        }
    }

    @ViewBuilder private var suggestions: some View {
        let sizes = options.size
        let colors = options.colors.compactMap { c in vocab.family(c.family).map { (c, $0) } }
        let materials = options.materials
        if !sizes.isEmpty || !colors.isEmpty || !materials.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sub("From the closet")
                FlowLayout {
                    ForEach(sizes, id: \.label) { s in
                        Chip(label: "Size \(s.label)", clears: false) { state.edit("size") { $0.size = s.value } }
                            .accessibilityIdentifier("review-suggest-size-\(s.label)")
                    }
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, pair in
                        let (color, family) = pair
                        let shade = family.shades.first { $0.key == color.shade }
                        Chip(label: shade?.label ?? family.label, hex: shade?.hex ?? family.hex, clears: false) {
                            tapColor(family.key, shade: color.shade)
                        }
                        .accessibilityIdentifier("review-suggest-color-\(family.key)")
                    }
                    ForEach(materials, id: \.self) { m in
                        Chip(label: vocab.materialLabel(m), clears: false) { tapMaterial(m, onlyAdd: true) }
                            .accessibilityIdentifier("review-suggest-material-\(m)")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("review-suggestions")
        }
    }

    private var kindSection: some View {
        section("Kind of item", tag: "kind") {
            FlowLayout {
                ForEach(vocab.kinds, id: \.key) { k in
                    choice(k.label, on: values.kind == k.key, id: "review-kind-\(k.key)") {
                        state.setKind(k.key, vocabulary: vocab)
                    }
                }
            }
        }
    }

    private var sizeSection: some View {
        let systems = vocab.sizeSystems(for: values.kind)
        let size = values.size
        let system = size.flatMap { systems.contains($0.system) ? $0.system : nil }
        let saved = vocab.sizeLabel(size)
        return section("Size", tag: "size") {
            FlowLayout {
                ForEach(systems, id: \.self) { s in
                    choice(Self.systemLabel[s] ?? s, on: system == s, id: "review-size-system-\(s)") { state.pickSize("system", s) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How it's sized")
            switch system ?? "" {
            case "letter":
                FlowLayout {
                    ForEach(vocab.size.letters, id: \.value) { l in
                        choice(l.value, on: size?.label == l.value, id: "review-size-\(l.value)", spoken: l.label) {
                            state.pickSize("label", l.value)
                        }
                    }
                }
            case "numeric":
                let region = size?.region ?? "US"
                regions(region)
                FlowLayout {
                    ForEach(vocab.numericSizes(region: region), id: \.self) { n in
                        choice(n, on: size?.label == n, id: "review-size-\(n)") { state.pickSize("label", n) }
                    }
                }
            case "waist-inseam":
                HStack(spacing: 12) {
                    inches("Waist", "waist", vocab.size.waist, size?.waist)
                    inches("Inseam", "inseam", vocab.size.inseam, size?.inseam)
                }
                Text("Inches. The inseam is the length.").font(.footnote).foregroundStyle(Hub.muted)
            case "shoe":
                let gender = size?.gender ?? "womens"
                let region = gender == "kids" ? "US" : (size?.region ?? "US")
                FlowLayout {
                    ForEach(vocab.size.genders, id: \.value) { g in
                        choice(g.label, on: gender == g.value, id: "review-shoe-\(g.value)") { state.pickSize("gender", g.value) }
                    }
                }
                if gender != "kids" { regions(region) }
                FlowLayout {
                    ForEach(vocab.shoeSizes(gender: gender, region: region), id: \.self) { n in
                        choice(n, on: size?.label?.uppercased() == n.uppercased(), id: "review-size-\(n)") {
                            if size?.gender == nil { state.pickSize("gender", gender) }
                            state.pickSize("label", n)
                        }
                    }
                }
                sub("Width")
                FlowLayout {
                    ForEach(vocab.size.widths, id: \.value) { w in
                        choice(w.label, on: size?.width == w.value, id: "review-width-\(w.value)") { state.pickSize("width", w.value) }
                    }
                }
            case "other":
                TextField("e.g. 0/3M", text: Binding(
                    get: { state.structured?.size?.label ?? "" },
                    set: { state.setPrintedSize($0) }
                ))
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .frame(minHeight: Hub.touch)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(Hub.borderStrong))
                .autocorrectionDisabled()
                .accessibilityLabel("Size as printed")
                .accessibilityIdentifier("review-size-printed")
            default:
                EmptyView()
            }
            if kind?.length ?? false, system == "letter" || system == "numeric" {
                sub("Length")
                FlowLayout {
                    ForEach(vocab.size.lengths, id: \.value) { l in
                        choice(l.label, on: (size?.length ?? "regular") == l.value, id: "review-length-\(l.value)") {
                            state.pickSize("length", l.value)
                        }
                    }
                }
            }
            if !saved.isEmpty {
                Text("Saved as \(saved)").font(.footnote).foregroundStyle(Hub.muted)
                    .accessibilityIdentifier("review-size-saved")
            }
        }
    }

    private var colorSection: some View {
        let picked = values.colors
        let focus = state.colorFocus.flatMap { picked.indices.contains($0) ? picked[$0] : nil }
        let family = focus.flatMap { vocab.family($0.family) }
        let words = picked.compactMap { c -> String? in
            guard let f = vocab.family(c.family) else { return nil }
            return f.shades.first { $0.key == c.shade }?.label ?? f.label
        }
        let store = picked.first { $0.name != nil }?.name
        return section("Color", tag: "colors", hint: "Up to \(vocab.colors.max) · first is main") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], spacing: 10) {
                ForEach(vocab.colors.families, id: \.key) { f in
                    ColorSwatch(family: f, index: picked.firstIndex { $0.family == f.key }, focused: focus?.family == f.key) {
                        tapColor(f.key, shade: nil)
                    }
                }
            }
            if let family, let focus, !family.shades.isEmpty {
                sub("\(family.label) shade (optional)")
                FlowLayout {
                    ForEach(family.shades, id: \.key) { s in
                        Chip(label: s.label, hex: s.hex, isOn: focus.shade == s.key, clears: false) { state.tapShade(s.key) }
                            .accessibilityIdentifier("review-shade-\(s.key)")
                    }
                }
            }
            if !words.isEmpty {
                Text(words.joined(separator: ", ") + (store.map { " · store calls it “\($0)”" } ?? ""))
                    .font(.footnote).foregroundStyle(Hub.muted)
                    .accessibilityIdentifier("review-colors-picked")
            }
            HStack(spacing: 8) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { camera = true } label: { Label("Match with camera", systemImage: "camera.viewfinder") }
                        .buttonStyle(.bordered)
                        .accessibilityHint("Point the camera at the garment; the color's name is spoken")
                        .accessibilityIdentifier("review-color-camera")
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("From a photo", systemImage: "photo")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("review-color-photo")
            }
            sub("Pattern")
            FlowLayout {
                ForEach(vocab.colors.patterns, id: \.value) { p in
                    choice(p.label, on: values.pattern == p.value, id: "review-pattern-\(p.value)") {
                        state.edit("pattern") { $0.pattern = $0.pattern == p.value ? nil : p.value }
                    }
                }
            }
        }
    }

    private var materialSection: some View {
        let picked = values.materials
        let total = picked.reduce(0) { $0 + ($1.percent ?? 0) }
        return section("Material", tag: "materials", hint: "Up to \(vocab.materials.max)") {
            ForEach(vocab.materials.groups, id: \.key) { g in
                sub(g.label)
                FlowLayout {
                    ForEach(g.choices, id: \.value) { c in
                        choice(c.label, on: picked.contains { $0.name == c.value }, id: "review-material-\(c.value)") {
                            tapMaterial(c.value, onlyAdd: false)
                        }
                    }
                }
            }
            if !picked.isEmpty {
                Toggle("Add blend percentages", isOn: $state.blend)
                    .tint(Hub.accent)
                    .accessibilityIdentifier("review-blend")
            }
            if state.blend, !picked.isEmpty {
                ForEach(Array(picked.enumerated()), id: \.element.name) { i, m in
                    HStack {
                        Text(vocab.materialLabel(m.name)).foregroundStyle(Hub.ink)
                        Spacer()
                        Stepper(value: Binding(
                            get: { state.structured?.materials[safeIndex: i]?.percent ?? 0 },
                            set: { value in
                                state.edit("materials") { v in
                                    if v.materials.indices.contains(i) { v.materials[i].percent = value == 0 ? nil : value }
                                }
                            }
                        ), in: 0...100, step: 5) {
                            Text("\(m.percent ?? 0)%").monospacedDigit().foregroundStyle(Hub.ink)
                        }
                        .fixedSize()
                        .accessibilityLabel("\(vocab.materialLabel(m.name)) percent")
                        .accessibilityValue("\(m.percent ?? 0) percent")
                        .accessibilityIdentifier("review-percent-\(m.name)")
                    }
                }
                Text(total == 100 ? "Adds up to 100%" : "Adds up to \(total)% (needs 100%)")
                    .font(.footnote).foregroundStyle(total == 100 ? Hub.muted : Hub.problem)
                    .accessibilityIdentifier("review-blend-total")
            }
        }
    }

    private func shapeSection(_ kind: ReviewKind) -> some View {
        let set = values.shape.count
        return DisclosureGroup(isExpanded: Binding(get: { shapeOpen || set > 0 }, set: { shapeOpen = $0 })) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(kind.shape, id: \.key) { row in
                    sub(row.label)
                    FlowLayout {
                        ForEach(row.choices, id: \.value) { c in
                            choice(c.label, on: values.shape[row.key] == c.value, id: "review-shape-\(row.key)-\(c.value)",
                                   spoken: "\(row.label), \(c.label)") {
                                state.tapShape(row.key, c.value)
                            }
                        }
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Text("Fit & shape (optional)\(set > 0 ? " · \(set) set" : "")")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Hub.ink)
                sourceTag("shape")
            }
            // On the title only: on the DisclosureGroup it replaced every chip's own identifier.
            .accessibilityIdentifier("review-shape")
        }
        .tint(Hub.ink)
    }

    // MARK: Actions

    private func tapColor(_ family: String, shade: String?) {
        if !state.tapColor(family, shade: shade, max: vocab.colors.max) {
            onToast("Up to \(vocab.colors.max) colors. Tap one twice to remove it.")
        }
    }

    private func tapMaterial(_ name: String, onlyAdd: Bool) {
        if !state.tapMaterial(name, max: vocab.materials.max, onlyAdd: onlyAdd) {
            onToast("Up to \(vocab.materials.max) materials")
        }
    }

    /// A photo or camera match: spoken, then picked (or its shade set).
    private func use(_ match: ColorMatch) {
        let full = !values.colors.contains { $0.family == match.family } && values.colors.count >= vocab.colors.max
        onToast(full ? "Looks like \(match.label). Remove a color to add it." : "Looks like \(match.label)")
        AccessibilityNotification.Announcement("Looks like \(match.label)").post()
        guard !full else { return }
        if let i = values.colors.firstIndex(where: { $0.family == match.family }) {
            state.edit("colors") { $0.colors[i].shade = match.shade }
            state.colorFocus = i
        } else {
            tapColor(match.family, shade: match.shade)
        }
    }

    // MARK: Pieces

    static let systemLabel = [
        "letter": "Letter", "numeric": "Number", "waist-inseam": "Waist × inseam", "shoe": "Shoe",
        "one-size": "One size", "other": "As printed",
    ]

    private func section<Content: View>(_ title: String, tag field: String, hint: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Hub.ink)
                    .accessibilityAddTraits(.isHeader)
                sourceTag(field)
                if let hint {
                    Spacer(minLength: 4)
                    Text(hint).font(.caption).foregroundStyle(Hub.muted)
                }
            }
            content()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-section-\(field)")
    }

    @ViewBuilder private func sourceTag(_ field: String) -> some View {
        if let text = state.structuredTag(field) {
            SourceTag(text: text, source: state.structuredSources[field] == "suggested" ? "suggested" : "email")
        }
    }

    private func sub(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(Hub.muted)
    }

    private func choice(_ label: String, on: Bool, id: String, spoken: String? = nil,
                        action: @escaping () -> Void) -> some View {
        Chip(label: label, isOn: on, clears: false, action: action)
            .accessibilityLabel(spoken ?? label)
            .accessibilityIdentifier(id)
    }

    private func regions(_ current: String) -> some View {
        HStack(spacing: 6) {
            ForEach(vocab.size.regions, id: \.self) { r in
                choice(r, on: current == r, id: "review-region-\(r)", spoken: "\(r) sizes") { state.pickSize("region", r) }
            }
        }
    }

    private func inches(_ label: String, _ field: String, _ list: [Int], _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            sub(label)
            Menu {
                Button("—") { state.setInches(field, nil) }
                ForEach(list, id: \.self) { n in Button("\(n)″") { state.setInches(field, n) } }
            } label: {
                HStack {
                    Text(value.map { "\($0)″" } ?? "—").foregroundStyle(Hub.ink)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Hub.muted)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: Hub.touch)
                .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Hub.radiusControl).strokeBorder(Hub.borderStrong))
            }
            .accessibilityLabel("\(label), inches")
            .accessibilityValue(value.map { "\($0)" } ?? "not set")
            .accessibilityIdentifier("review-\(field)")
        }
        .frame(maxWidth: .infinity)
    }
}

/// One core color: a round swatch with its name, MAIN on the first pick.
struct ColorSwatch: View {
    let family: ColorFamily
    /// Its place among the picked colors (0 = main), nil when not picked.
    let index: Int?
    let focused: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack(alignment: .top) {
                    Circle()
                        .fill(fill)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
                        .frame(width: 40, height: 40)
                        .padding(3)
                        .overlay(Circle().strokeBorder(index != nil ? Hub.accent : .clear, lineWidth: focused ? 3 : 2))
                    if index != nil {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 1)
                            .frame(width: 46, height: 46)
                    }
                    if index == 0 {
                        Text("MAIN")
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .foregroundStyle(Hub.onAccent)
                            .background(Hub.accent, in: Capsule())
                            .offset(y: -6)
                    }
                }
                Text(family.label).font(.caption2).foregroundStyle(Hub.ink).lineLimit(1)
            }
            .frame(minWidth: 56, minHeight: Hub.touch)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(family.label + (index == 0 ? ", main color" : ""))
        .accessibilityAddTraits(index != nil ? .isSelected : [])
        .accessibilityIdentifier("review-color-\(family.key)")
    }

    private var fill: AnyShapeStyle {
        if family.key == "multicolour" {
            return AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
        }
        return AnyShapeStyle(Color(hexString: family.hex))
    }
}

// MARK: - Care symbols

/// Care symbols grouped like the tag (ISO 3758): one per row, "Do not" turns the
/// rest of its row off, hand wash turns the machine cycles off.
struct CareSymbolPicker: View {
    @Binding var state: PurchaseReviewState
    let vocab: ReviewVocabulary

    static let rowLabel = [
        "temperature": "Temperature", "cycle": "Cycle", "tumble": "Tumble", "natural": "Natural",
        "dry clean": "Dry clean", "wet clean": "Wet clean",
    ]

    var body: some View {
        let picked = state.structured?.careSymbols ?? []
        let off = vocab.turnedOff(picked)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Care symbols").font(.headline).foregroundStyle(Hub.ink).accessibilityAddTraits(.isHeader)
                if let text = state.structuredTag("care_symbols") { SourceTag(text: text, source: "email") }
                Spacer()
                Text("Match the tag").font(.caption).foregroundStyle(Hub.muted)
            }
            if !picked.isEmpty {
                HStack(spacing: 6) {
                    ForEach(picked, id: \.self) { code in CareGlyph(code: code, size: 24).foregroundStyle(Hub.ink) }
                    Spacer()
                    Button("Clear") { state.edit("care_symbols") { $0.careSymbols = [] } }
                        .font(.subheadline)
                        .accessibilityIdentifier("review-care-clear")
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Picked: " + picked.compactMap { vocab.symbol($0).map(spoken) }.joined(separator: ", "))
                .accessibilityIdentifier("review-care-summary")
            }
            ForEach(vocab.care.groups, id: \.key) { group in
                let symbols = vocab.care.symbols.filter { $0.group == group.key }
                let rows = symbols.map(\.row).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(group.label).font(.subheadline.weight(.semibold)).foregroundStyle(Hub.ink)
                            .accessibilityAddTraits(.isHeader)
                        if let hint = group.hint { Text(hint).font(.caption).foregroundStyle(Hub.muted) }
                    }
                    ForEach(rows, id: \.self) { row in
                        if rows.count > 1 || Self.rowLabel[row] != nil {
                            Text(Self.rowLabel[row] ?? row.capitalized).font(.caption.weight(.medium)).foregroundStyle(Hub.muted)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 4)], alignment: .leading, spacing: 8) {
                            ForEach(symbols.filter { $0.row == row }, id: \.code) { symbol in
                                CareChip(symbol: symbol, isOn: picked.contains(symbol.code),
                                         isOff: !picked.contains(symbol.code) && off.contains(symbol.code),
                                         spoken: "\(group.label) \(Self.rowLabel[row] ?? ""), \(spoken(symbol))") {
                                    state.tapCare(symbol.code, vocabulary: vocab)
                                }
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .accessibilityIdentifier("review-care-symbols")
    }

    private func spoken(_ s: CareSymbol) -> String {
        s.kind == "never" ? "Do not" : [s.word.replacingOccurrences(of: " / ", with: " or "), s.detail.replacingOccurrences(of: "°", with: " degrees")]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// One care symbol: a round chip with the glyph, the word tags print, and the detail.
struct CareChip: View {
    let symbol: CareSymbol
    let isOn: Bool
    let isOff: Bool
    let spoken: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    CareGlyph(code: symbol.code, size: 30)
                        .foregroundStyle(isOn ? Hub.onAccent : (symbol.kind == "never" ? Hub.problem : Hub.ink))
                        .frame(width: 48, height: 48)
                        .background(isOn ? Hub.accent : Hub.card, in: Circle())
                        .overlay(Circle().strokeBorder(isOn ? .clear : Hub.borderStrong))
                    if isOn {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(Hub.onAccent, Hub.ok)
                            .offset(x: 3, y: -3)
                    }
                }
                Text(symbol.word.isEmpty ? symbol.label : symbol.word)
                    .font(.caption2.weight(.medium)).foregroundStyle(Hub.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8)
                if !symbol.detail.isEmpty {
                    Text(symbol.detail).font(.caption2).foregroundStyle(Hub.muted)
                }
            }
            .frame(minWidth: 56)
            .opacity(isOff ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isOff)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(isOff ? "Turned off by another symbol" : "")
        .accessibilityIdentifier("review-care-\(symbol.code)")
    }
}

/// ISO 3758 care symbols, drawn in a 40 × 40 box (the panel's CARE_SVG).
struct CareGlyph: View {
    let code: String
    var size: CGFloat = 28

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 40
            context.scaleBy(x: k, y: k)
            Self.draw(code, in: &context)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let line = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
    private static let thin = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)

    static func draw(_ code: String, in c: inout GraphicsContext) {
        let ink = GraphicsContext.Shading.foreground
        func stroke(_ path: Path, _ style: StrokeStyle = line) { c.stroke(path, with: ink, style: style) }
        func seg(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ style: StrokeStyle = line) {
            stroke(Path { $0.move(to: CGPoint(x: x1, y: y1)); $0.addLine(to: CGPoint(x: x2, y: y2)) }, style)
        }
        func dots(_ n: Int, y: CGFloat, cx: CGFloat = 20, gap: CGFloat = 5.2, r: CGFloat = 1.9) {
            let x0 = cx - gap * CGFloat(n - 1) / 2
            for i in 0..<n {
                let x = x0 + CGFloat(i) * gap
                c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: ink)
            }
        }
        func cross() { seg(6, 6, 34, 34); seg(34, 6, 6, 34) }
        func tub() {
            stroke(Path { p in
                p.move(to: CGPoint(x: 5, y: 13))
                for i in 0..<5 {
                    let x = 5 + CGFloat(i) * 6
                    p.addQuadCurve(to: CGPoint(x: x + 6, y: 13), control: CGPoint(x: x + 3, y: 9))
                }
            })
            stroke(Path { p in
                p.move(to: CGPoint(x: 5, y: 13)); p.addLine(to: CGPoint(x: 9, y: 30))
                p.addLine(to: CGPoint(x: 31, y: 30)); p.addLine(to: CGPoint(x: 35, y: 13))
            })
        }
        func bars(_ n: Int) { for i in 0..<n { let y = 35.5 + CGFloat(i) * 3.2; seg(9, y, 31, y, thin) } }
        func triangle() {
            stroke(Path { p in
                p.move(to: CGPoint(x: 20, y: 6)); p.addLine(to: CGPoint(x: 35, y: 32))
                p.addLine(to: CGPoint(x: 5, y: 32)); p.closeSubpath()
            })
        }
        func square() { stroke(Path(roundedRect: CGRect(x: 6, y: 6, width: 28, height: 28), cornerRadius: 1.5)) }
        func circle(_ r: CGFloat) { stroke(Path(ellipseIn: CGRect(x: 20 - r, y: 20 - r, width: r * 2, height: r * 2))) }
        func iron() {
            stroke(Path { p in
                p.move(to: CGPoint(x: 5, y: 29)); p.addLine(to: CGPoint(x: 34, y: 29)); p.addLine(to: CGPoint(x: 34, y: 21))
                p.addQuadCurve(to: CGPoint(x: 28, y: 15), control: CGPoint(x: 34, y: 15))
                p.addLine(to: CGPoint(x: 15, y: 15))
                p.addQuadCurve(to: CGPoint(x: 5, y: 29), control: CGPoint(x: 8, y: 15))
                p.closeSubpath()
            })
            stroke(Path { p in
                p.move(to: CGPoint(x: 14, y: 15)); p.addQuadCurve(to: CGPoint(x: 19, y: 10), control: CGPoint(x: 14, y: 10))
                p.addLine(to: CGPoint(x: 31, y: 10))
            })
        }
        func letter(_ text: String) {
            c.draw(Text(text).font(.system(size: 15, weight: .bold)), at: CGPoint(x: 20, y: 20.5))
        }
        func hand() {
            stroke(Path { p in
                p.move(to: CGPoint(x: 15.5, y: 27)); p.addLine(to: CGPoint(x: 15.5, y: 19.5))
                p.move(to: CGPoint(x: 17.9, y: 22.5)); p.addLine(to: CGPoint(x: 17.9, y: 16.5))
                p.move(to: CGPoint(x: 20.3, y: 22.5)); p.addLine(to: CGPoint(x: 20.3, y: 15.9))
                p.move(to: CGPoint(x: 22.7, y: 22.5)); p.addLine(to: CGPoint(x: 22.7, y: 17.5))
                p.move(to: CGPoint(x: 25.1, y: 19.5)); p.addLine(to: CGPoint(x: 25.1, y: 27))
                p.addQuadCurve(to: CGPoint(x: 21.6, y: 30.5), control: CGPoint(x: 25.1, y: 30.5))
                p.addLine(to: CGPoint(x: 18.6, y: 30.5))
                p.addQuadCurve(to: CGPoint(x: 15.5, y: 27), control: CGPoint(x: 15.5, y: 30.5))
            }, StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }

        switch code {
        case "hand": tub(); hand()
        case "w30": tub(); dots(1, y: 23)
        case "w40": tub(); dots(2, y: 23)
        case "w50": tub(); dots(3, y: 23)
        case "w60": tub(); dots(4, y: 23)
        case "w70": tub(); dots(5, y: 23, gap: 4.4, r: 1.6)
        case "w95": tub(); dots(6, y: 23, gap: 3.8, r: 1.5)
        case "normal": tub()
        case "perm": tub(); bars(1)
        case "gentle": tub(); bars(2)
        case "nowash": tub(); cross()
        case "bleach": triangle()
        case "nonchlor": triangle(); seg(16, 31, 23, 16, thin); seg(22, 31, 27, 21, thin)
        case "nobleach": triangle(); seg(9, 11, 31, 33); seg(31, 11, 9, 33)
        case "tnoheat": square(); c.fill(Path(ellipseIn: CGRect(x: 10.5, y: 10.5, width: 19, height: 19)), with: ink)
        case "tlow": square(); circle(9.5); dots(1, y: 20)
        case "tmed": square(); circle(9.5); dots(2, y: 20)
        case "thigh": square(); circle(9.5); dots(3, y: 20)
        case "notumble": square(); circle(9.5); cross()
        case "line":
            square()
            stroke(Path { $0.move(to: CGPoint(x: 8, y: 10)); $0.addQuadCurve(to: CGPoint(x: 32, y: 10), control: CGPoint(x: 20, y: 22)) })
        case "drip": square(); seg(14, 11, 14, 29); seg(20, 11, 20, 29); seg(26, 11, 26, 29)
        case "flat": square(); seg(11, 20, 29, 20)
        case "shade": square(); seg(6, 16, 16, 6, thin); seg(6, 22, 22, 6, thin)
        case "ilow": iron(); dots(1, y: 23, cx: 21)
        case "imed": iron(); dots(2, y: 23, cx: 21)
        case "ihigh": iron(); dots(3, y: 23, cx: 21)
        case "nosteam":
            iron(); seg(12, 31, 9, 37, thin); seg(20, 31, 20, 37, thin); seg(28, 31, 31, 37, thin); seg(6, 38, 34, 31, thin)
        case "noiron": iron(); cross()
        case "dryclean": circle(13)
        case "dcP": circle(13); letter("P")
        case "dcF": circle(13); letter("F")
        case "nodryclean": circle(13); cross()
        case "wet": circle(13); letter("W")
        case "nowet": circle(13); letter("W"); cross()
        default: break
        }
    }
}

// MARK: - Color from a picture

enum ColorSampler {
    /// The average color of the middle 40% of a picture (where the garment is).
    static func average(_ data: Data) -> (red: Double, green: Double, blue: Double)? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        return average(image)
    }

    static func average(_ image: CGImage) -> (red: Double, green: Double, blue: Double)? {
        let w = CGFloat(image.width), h = CGFloat(image.height), side = min(w, h) * 0.4
        guard side >= 1, let crop = image.cropping(to: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)) else {
            return nil
        }
        let n = 24
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { return nil }
        var sum = (0.0, 0.0, 0.0)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            sum.0 += Double(pixels[i]); sum.1 += Double(pixels[i + 1]); sum.2 += Double(pixels[i + 2])
        }
        let count = Double(n * n)
        return (sum.0 / count, sum.1 / count, sum.2 / count)
    }
}

extension Array {
    subscript(safeIndex i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
