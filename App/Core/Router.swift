import Foundation
import LaundryAPI
import Observation
import SwiftUI
import UIKit

enum AppTab: String, Hashable, CaseIterable {
    /// `scan` is the tab bar's centre slot under the Scan button, and `add` opens
    /// the Add sheet; neither is ever selected.
    case home, closet, scan, add, settings
}

/// One run of "Add a garment" (a sheet): from the Add tab, an unknown tag, or a
/// purchase card ("New garment from this").
struct AddRequest: Identifiable, Equatable {
    let id = UUID()
    var uid: String?
    var card: PurchaseCard?
    static func == (a: AddRequest, b: AddRequest) -> Bool { a.id == b.id }
}

/// Navigation state, so deep links, widgets and intents can drive the UI.
@MainActor
@Observable
final class Router {
    var tab: AppTab = .home
    var homePath = NavigationPath()
    var closetPath = NavigationPath()
    var settingsPath = NavigationPath()
    var closetFilters = ClosetFilters()
    var closetSelecting = false
    var showPurchases = false
    /// The Add sheet while it's open.
    var addRequest: AddRequest?
    /// A tag for the Add sheet that's already open (a Scan inside it).
    var addUID: String?
    /// A purchase card for the Add sheet that's already open.
    var addCard: PurchaseCard?
    /// Purchase inbox review mode (one card at a time).
    var reviewingPurchases = false
    /// Home should fetch today's outfit (the morning notification was tapped).
    var requestToday = false
    /// Closet shows Tried & returned (v0.3.2).
    var showTryons = false

    func openTryons() {
        tab = .closet
        let wasDeeper = !closetPath.isEmpty || showPurchases
        closetPath = NavigationPath()
        showPurchases = false
        guard wasDeeper else { showTryons = true; return }
        // Pop to the Closet first; a push in the same update is dropped.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            showTryons = true
        }
    }

    func reset() {
        tab = .home
        homePath = NavigationPath()
        closetPath = NavigationPath()
        settingsPath = NavigationPath()
        closetFilters = ClosetFilters()
        addRequest = nil
        addUID = nil
        addCard = nil
        showPurchases = false
        reviewingPurchases = false
        requestToday = false
        showTryons = false
    }

    /// Open the Closet with these filters (Home tiles, widgets).
    func drill(_ filters: ClosetFilters) {
        closetFilters = filters
        closetPath = NavigationPath()
        tab = .closet
    }

    /// Settings → "Review one by one": the Closet with only the garments that have no owner.
    func reviewUnowned() {
        closetSelecting = false
        showPurchases = false
        showTryons = false
        drill(.withoutOwner)
    }

    func openGarment(_ id: String) {
        tab = .closet
        closetPath = NavigationPath()
        closetPath.append(GarmentRoute(id: id))
    }

    func add(uid: String?) {
        if addRequest != nil {
            if let uid { addUID = uid }
        } else {
            present(AddRequest(uid: uid))
        }
    }

    /// "New garment from this": Add with the card's name and owner, matched when saved.
    func add(fromCard card: PurchaseCard) {
        reviewingPurchases = false
        if addRequest != nil { addCard = card } else { present(AddRequest(card: card)) }
    }

    /// Opens the Add sheet once whatever is closing (review, unknown-tag sheet,
    /// match picker) has gone: UIKit drops a sheet presented mid-dismissal.
    private func present(_ request: AddRequest) {
        Task { @MainActor in
            for _ in 0..<25 where Self.isPresenting { try? await Task.sleep(for: .milliseconds(80)) }
            addRequest = request
        }
    }

    private static var isPresenting: Bool {
        let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }?.rootViewController
        return root?.presentedViewController != nil
    }

    /// The purchase inbox (Home card, Closet chip, `laundryhub://purchases`).
    func openPurchases(review: Bool = false) {
        tab = .closet
        closetPath = NavigationPath()
        closetPath.append(PurchasesRoute())
        reviewingPurchases = review
    }

    /// `laundryhub://closet?location=in_wash&bin=<id>`, `laundryhub://garment/<id>`,
    /// `laundryhub://scan`, `laundryhub://add?uid=…`. The `auth` host is OAuth's.
    func handle(_ url: URL, scanner: ScanController) {
        guard url.scheme == "laundryhub" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        switch url.host() {
        case "home": tab = .home
        case "closet":
            var filters = ClosetFilters()
            if let location = value("location") { filters.locations = [location] }
            if let bin = value("bin") { filters.bins = [bin] }
            drill(filters)
        case "garment": openGarment(url.lastPathComponent)
        case "scan":
            #if DEBUG
            // Screenshots and UI tests: `laundryhub://scan?uid=…` answers as if the phone read that tag.
            if let uid = value("uid"), ProcessInfo.processInfo.arguments.contains("-demo") {
                Task {
                    // Wait for the first sync, so the tag is known (as on a real phone).
                    for _ in 0..<100 {
                        if let model = scanner.model, model.store.hasData, model.engine?.isConnected == true,
                           model.engine?.isSyncing == false { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    await scanner.handle(uid: uid)
                }
                return
            }
            #endif
            scanner.start()
        case "add": add(uid: value("uid"))
        case "purchases": openPurchases()
        default: break
        }
    }
}

struct GarmentRoute: Hashable { var id: String }
struct PurchasesRoute: Hashable {}
