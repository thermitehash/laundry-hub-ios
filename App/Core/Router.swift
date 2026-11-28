import Foundation
import LaundryAPI
import Observation
import SwiftUI

enum AppTab: String, Hashable, CaseIterable {
    /// `scan` is the tab bar's centre slot under the Scan button; it's never selected.
    case home, closet, scan, add, settings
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
    /// Add flow prefilled with a tag (unknown tap, deep link).
    var addUID: String?
    /// Add flow started from a purchase card ("New garment from this").
    var addCard: PurchaseCard?
    /// Purchase inbox review mode (one card at a time).
    var reviewingPurchases = false

    func reset() {
        tab = .home
        homePath = NavigationPath()
        closetPath = NavigationPath()
        settingsPath = NavigationPath()
        closetFilters = ClosetFilters()
        addUID = nil
        addCard = nil
        showPurchases = false
        reviewingPurchases = false
    }

    /// Open the Closet with these filters (Home tiles, widgets).
    func drill(_ filters: ClosetFilters) {
        closetFilters = filters
        closetPath = NavigationPath()
        tab = .closet
    }

    func openGarment(_ id: String) {
        tab = .closet
        closetPath = NavigationPath()
        closetPath.append(GarmentRoute(id: id))
    }

    func add(uid: String?) {
        addUID = uid
        tab = .add
    }

    /// "New garment from this": Add with the card's name and owner, matched when saved.
    func add(fromCard card: PurchaseCard) {
        reviewingPurchases = false
        addCard = card
        tab = .add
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
        case "scan": scanner.start()
        case "add": add(uid: value("uid"))
        case "purchases": openPurchases()
        default: break
        }
    }
}

struct GarmentRoute: Hashable { var id: String }
struct PurchasesRoute: Hashable {}
