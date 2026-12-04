import HAClient
import SwiftUI

// 1.9 (12): Settings → Home Assistant. Add, edit or clear the Home and Remote
// addresses, replace a long-lived token, the "Use as Home?" suggestion and the
// warning when an address points at another Home Assistant. Every change is
// checked by connecting first; nothing is saved when the check fails.

extension ServerRoute.Using: @retroactive Identifiable {
    public var id: String { rawValue }
}

/// "Home points to a different Home Assistant than Remote. Edit Home."
struct MismatchRow: View {
    let slot: ServerRoute.Using
    let edit: () -> Void

    private var other: ServerRoute.Using { slot == .home ? .remote : .home }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("\(slot.rawValue) points to a different Home Assistant than \(other.rawValue). Laundry Hub isn't syncing through it.")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Hub.problem)
            }
            .font(.subheadline)
            Button("Edit \(slot.rawValue)", action: edit)
                .buttonStyle(.borderless)
                .fontWeight(.semibold)
                .accessibilityIdentifier("mismatch-edit-\(slot.rawValue.lowercased())")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mismatch-\(slot.rawValue.lowercased())")
    }
}

/// "Found 192.168.1.38:8123 on your network. Use as Home?"
struct HomeSuggestionRow: View {
    @Environment(AppModel.self) private var model
    let address: URL
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Found \(ServerRoute.display(address) ?? "an address") on your network. Use as Home?")
            } icon: {
                Image(systemName: "wifi").foregroundStyle(Hub.accent)
            }
            .font(.subheadline)
            if let error {
                Text(error).font(.footnote).foregroundStyle(Hub.problem)
            }
            HStack(spacing: 20) {
                Button {
                    Task { await use() }
                } label: {
                    if checking { ProgressView() } else { Text("Use").fontWeight(.semibold) }
                }
                .disabled(checking)
                .accessibilityIdentifier("suggestion-use")
                Button("Not now") { model.dismissHomeSuggestion() }
                    .foregroundStyle(Hub.muted)
                    .disabled(checking)
                    .accessibilityIdentifier("suggestion-not-now")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-suggestion")
    }

    private func use() async {
        checking = true
        error = nil
        defer { checking = false }
        do { try await model.useSuggestedHome() } catch { self.error = error.localizedDescription }
    }
}

/// Settings → Home Assistant → Access token (long-lived) or how this account signed in.
struct CredentialRow: View {
    @Environment(AppModel.self) private var model
    let replace: () -> Void

    var body: some View {
        switch model.account?.credentials {
        case .longLived?:
            Button(action: replace) {
                LabeledContent {
                    HStack(spacing: 8) {
                        Text(model.maskedToken ?? "••••••").monospaced().foregroundStyle(.secondary)
                        Text("Replace").foregroundStyle(Hub.accent)
                    }
                } label: {
                    Text("Access token").foregroundStyle(.primary)
                }
            }
            .tint(.primary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Access token, ending in \(model.maskedToken.map { String($0.suffix(4)) } ?? "hidden")")
            .accessibilityHint("Replaces the long-lived access token")
            .accessibilityIdentifier("access-token")
        case .oauth?:
            LabeledContent("Sign-in", value: "Signed in with Home Assistant")
                .accessibilityIdentifier("access-token")
        case .demo?:
            LabeledContent("Sign-in", value: "Demo")
                .accessibilityIdentifier("access-token")
        case nil:
            EmptyView()
        }
    }
}

/// Add or edit one address. Home may be shown in full; Remote never is: its
/// field starts empty, with the masked current value as the hint.
struct AddressEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let slot: ServerRoute.Using
    @State private var text = ""
    @State private var checking = false
    @State private var error: String?
    @State private var confirmClear = false
    @FocusState private var focused: Bool

    private var current: URL? { model.account?.server.address(slot) }
    private var other: URL? { model.account?.server.address(slot == .home ? .remote : .home) }

    private var placeholder: String {
        if let current { return ServerRoute.label(current, slot: slot) ?? "" }
        return slot == .home ? "192.168.1.38:8123" : "example.ui.nabu.casa"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(placeholder, text: $text)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit { Task { await save() } }
                        .disabled(checking)
                        .accessibilityIdentifier("address-field")
                } header: {
                    Text(slot == .home ? "Home address" : "Remote address")
                } footer: {
                    Text(slot == .home
                         ? "The address on your home Wi-Fi, like 192.168.1.38:8123 or homeassistant.local:8123. Laundry Hub uses it when it answers and Remote otherwise."
                         : "The address from anywhere, like your Nabu Casa address or your own domain. \(current == nil ? "" : "Type the full new address; the current one stays hidden. ")Laundry Hub uses it when Home doesn't answer.")
                }
                if checking {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Checking it's the same Home Assistant…").foregroundStyle(Hub.muted)
                        }
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Hub.problem)
                            .accessibilityIdentifier("address-error")
                    }
                }
                if current != nil {
                    Section {
                        Button("Clear \(slot.rawValue) address", role: .destructive) { confirmClear = true }
                            .disabled(other == nil || checking)
                            .accessibilityIdentifier("address-clear")
                    } footer: {
                        if other == nil {
                            Text("This is your only address, so it can't be cleared. Edit it instead.")
                        }
                    }
                }
                Section {
                    Text("Before saving, Laundry Hub connects once to the new address with your current sign-in and checks it's the same Home Assistant (name and version). If it isn't, nothing changes.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                }
            }
            .navigationTitle(current == nil ? "Add \(slot.rawValue)" : "Edit \(slot.rawValue)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("address-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                        .accessibilityIdentifier("address-save")
                }
            }
            .confirmationDialog("Clear the \(slot.rawValue) address?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { Task { await clear() } }
            } message: {
                Text("Laundry Hub will only use your \(slot == .home ? "Remote" : "Home") address.")
            }
            .interactiveDismissDisabled(checking)
        }
        .onAppear {
            // Home may be shown in full, so editing starts from it. Remote starts empty.
            if slot == .home, let current { text = ServerRoute.display(current) ?? "" }
            focused = true
        }
    }

    private func save() async {
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false }
        do {
            try await model.saveAddress(slot, text: text)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func clear() async {
        error = nil
        do {
            try await model.clearAddress(slot)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Settings → Access token → Replace. The new token is checked by connecting
/// with it; the current one stays on any failure.
struct TokenReplaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var checking = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Current", value: model.maskedToken ?? "••••••")
                        .monospaced()
                    SecureField("Paste the new token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .disabled(checking)
                        .accessibilityIdentifier("token-field")
                } header: {
                    Text("Long-lived access token")
                } footer: {
                    Text("Create one in Home Assistant → your profile → Security → Long-lived access tokens. Laundry Hub connects with the new token before saving it, and keeps the current one if that fails. Your Home and Remote addresses don't change.")
                }
                if checking {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Checking the new token…").foregroundStyle(Hub.muted)
                        }
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Hub.problem)
                            .accessibilityIdentifier("token-error")
                    }
                }
            }
            .navigationTitle("Replace token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("token-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                        .accessibilityIdentifier("token-save")
                }
            }
            .interactiveDismissDisabled(checking)
        }
        .onAppear { focused = true }
    }

    private func save() async {
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false }
        do {
            try await model.replaceToken(token)
            token = ""
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
