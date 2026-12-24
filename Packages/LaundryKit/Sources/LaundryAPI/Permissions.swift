import Foundation

/// The server's command policies (docs/app-api.md, `access.py` in v0.2.3).
public enum Policy: String, Sendable {
    /// Anyone allowed in; results filtered to the caller's owner.
    case read
    /// Admins, or a member acting on their own garment.
    case own
    /// Admins, or members (actions on own garments only).
    case tap
    /// Admins only.
    case admin
    /// Admins, or a member acting on a purchase card assigned to them (v0.2.6).
    case assigned
    /// Admins, or a member creating a garment for themselves (their own tap, or untagged).
    case enrol

    public static func of(_ command: String) -> Policy {
        switch command {
        case "api_info", "data", "changes", "subscribe", "photo/url", "hello", "unknown/link_candidates": .read
        // v0.2.4 enrol / v0.2.8 untagged: members create garments for themselves.
        case "garment/create": .enrol
        case "tap": .tap
        // describe_fields / reset_field became admin-only in v0.2.4.
        case "garment/update", "garment/wardrobe",
             "photo/upload", "photo/delete", "photo/remove", "photo/reorder",
             // v0.2.8: tags and wears on their own garments.
             "garment/manual_state", "garment/attach_tag", "garment/attach_cancel", "garment/remove_tag",
             "garment/wear", "garment/wear_undo",
             // v0.3: outings, fit, keep/sell, returns and refresh on their own garments.
             "garment/pile_action", "garment/standby", "garment/structured", "fit/answer", "fit/skip", "fit/retire_dismiss", "garment/still_want",
             "garment/lifecycle", "garment/listing", "garment/returned", "garment/refresh_from_link": .own
        // v0.3: per-person reads and writes (members: their own person, filtered by the server).
        case "fit/pause", "owner/settings", "suggest/get", "suggest/respond", "stats/get", "tryon/list",
             "tryon/update", "tryon/delete", "tryon/add", "tryon/read_label", "import/preview", "import/screenshot",
             "garment/from_photos", "import/save", "garment/drafts",
             // v0.3.7 / v0.3.8: the bulk care screen (own garments only), rules and load plans.
             "care/bulk_confirm", "care/rules", "load/plan",
             // v0.3.28: members pick for themselves.
             "wearing/set", "outfit_card": .read
        // v0.3.7: confirm or re-suggest care on their own garments.
        case "care/confirm", "care/suggest", "care/undo_learned": .own
        // v0.3.8: anyone may run a load (members see only their own garments in it).
        case "load/start", "load/done", "load/cancel", "load/pause", "load/dry_set": .tap
        // v0.2.6 "purchase" policy: members match and dismiss cards assigned to them.
        case "purchases/match", "purchases/dismiss", "tryon/from_card", "purchases/new_garment",
             "purchases/review_values": .assigned
        default: .admin
        }
    }

    /// Parameters a member may send for an `own` command (beyond `garment_id`/`if_rev`).
    /// `nil` = no per-field limit.
    public static func memberFields(_ command: String) -> Set<String>? {
        switch command {
        case "garment/update": ["name", "notes"]
        case "garment/wardrobe": ["size", "wear_for"]
        default: nil
        }
    }
}

/// What the signed-in user may do. The UI hides what isn't allowed; the
/// server enforces the same rules.
public struct Permissions: Sendable, Hashable {
    public var role: Role
    public var owner: String?
    public var capabilities: Set<String>
    public var wardrobeEnabled: Bool

    public init(role: Role, owner: String?, capabilities: [String], wardrobeEnabled: Bool) {
        self.role = role
        self.owner = owner
        self.capabilities = Set(capabilities)
        self.wardrobeEnabled = wardrobeEnabled
    }

    public init(_ info: APIInfo) {
        self.init(role: info.role, owner: info.owner, capabilities: info.capabilities,
                  wardrobeEnabled: info.wardrobeEnabled)
    }

    public static let admin = Permissions(
        role: .admin, owner: nil,
        capabilities: [Capability.phoneTap, Capability.changes, Capability.ifRev, Capability.purchases,
                       Capability.aiDescribe, Capability.urlImport],
        wardrobeEnabled: true
    )

    public var isAdmin: Bool { role == .admin }

    /// Members see only their owner's garments (the server filters too).
    public func owns(_ garment: Garment?) -> Bool {
        guard let garment else { return false }
        return owner != nil && garment.owner == owner
    }

    public func canSee(_ garment: Garment) -> Bool { isAdmin || owns(garment) }

    /// The single check: may this command be sent for this garment?
    public func allows(_ command: LaundryCommand, garment: Garment? = nil) -> Bool {
        if isAdmin { return true }
        switch Policy.of(command.name) {
        case .read: return true
        case .admin: return false
        case .assigned: return false  // needs the card: see `allows(_:card:)`
        case .enrol:
            guard owner != nil else { return false }
            let forSelf = command.params["owner"].map { $0 == .null || $0.stringValue == owner } ?? true
            let tagged = command.params["uid"]?.stringValue?.isEmpty == false
            return forSelf && (tagged ? capabilities.contains(Capability.memberEnroll) : capabilities.contains(Capability.untaggedGarments))
        case .tap: return command.params["action"] == nil || owns(garment)
        case .own:
            guard owns(garment) else { return false }
            guard let allowed = Policy.memberFields(command.name) else { return true }
            let sent = Set(command.params.keys).subtracting(["garment_id", "if_rev"])
            return sent.isSubset(of: allowed)
        }
    }

    /// Purchase-card commands: admins, or members on cards assigned to them
    /// when the server has `purchase_assign`.
    public func allows(_ command: LaundryCommand, card: PurchaseCard?) -> Bool {
        if isAdmin { return true }
        guard Policy.of(command.name) == .assigned, capabilities.contains(Capability.purchaseAssign),
              let card, let owner else { return false }
        return card.owner == owner
    }

    // MARK: UI conveniences (all derived from `allows`)

    public func canEdit(_ garment: Garment) -> Bool {
        allows(.updateGarment(garment.id, ["name": ""]), garment: garment)
    }

    /// Edit one field in Garment detail ("name", "notes", "owner", "wash_bin",
    /// "dry_type", "brand", "size", "purchase", "wear_for", "uniform",
    /// "description", "photos").
    public func canEditField(_ field: String, of garment: Garment) -> Bool {
        switch field {
        case "name", "notes", "owner", "wash_bin", "dry_type":
            allows(.updateGarment(garment.id, [field: .null]), garment: garment)
        case "brand", "size", "purchase", "wear_for", "uniform":
            allows(.wardrobe(garment.id, [field: .null]), garment: garment)
        case "description": allows(.describeFields(garment.id, [:]), garment: garment)
        case "photos": allows(.removePhoto(garment.id, ""), garment: garment)
        default: isAdmin
        }
    }

    public var canDelete: Bool { isAdmin }
    public var canCreateGarments: Bool { isAdmin }
    /// v0.2.8: untagged garments (admins any owner; members for themselves).
    public var hasUntagged: Bool { capabilities.contains(Capability.untaggedGarments) }
    public var canCreateUntagged: Bool { hasUntagged && (isAdmin || owner != nil) }
    /// The Add tab's flow: admins always; members when they can make untagged garments.
    public var canUseAddFlow: Bool { isAdmin || canCreateUntagged }
    public var hasWearLog: Bool { capabilities.contains(Capability.wearLog) }
    public func canWear(_ garment: Garment) -> Bool { hasWearLog && allows(.wear(garment.id), garment: garment) }
    /// Attach, move, replace and remove tags on this garment.
    public func canManageTags(_ garment: Garment) -> Bool { hasUntagged && allows(.removeTag(garment.id), garment: garment) }
    public var canManageZones: Bool { isAdmin }
    public var canBulkEdit: Bool { isAdmin }
    public var canDismissUnknownTags: Bool { isAdmin }
    public var canChangeOwner: Bool { isAdmin }
    /// v0.3.10: give every garment without an owner to one person.
    public var canAssignUnowned: Bool { isAdmin && capabilities.contains(Capability.assignUnowned) }
    public var canUsePurchases: Bool { isAdmin && wardrobeEnabled && capabilities.contains(Capability.purchases) }
    /// The purchase inbox: admins with purchases, or members whose cards can be assigned to them.
    public var canSeePurchaseInbox: Bool {
        canUsePurchases || (!isAdmin && wardrobeEnabled && capabilities.contains(Capability.purchaseAssign))
    }
    public var hasPurchaseGroups: Bool { capabilities.contains(Capability.purchaseGroups) }
    public var hasPurchaseAssign: Bool { capabilities.contains(Capability.purchaseAssign) }
    /// Assigning cards to people is the admin's job.
    public var canAssignPurchases: Bool { isAdmin && hasPurchaseAssign }
    public var canEditPurchaseGroups: Bool { isAdmin && hasPurchaseGroups }
    public var canDescribe: Bool { isAdmin && wardrobeEnabled && capabilities.contains(Capability.aiDescribe) }
    public var canImportURL: Bool { isAdmin && wardrobeEnabled && capabilities.contains(Capability.urlImport) }
    public var canPhoneTap: Bool { capabilities.contains(Capability.phoneTap) }

    /// `garment/set_location` (manual move) is admin-only.
    public func canSetLocation(_ garment: Garment) -> Bool { isAdmin }

    /// Members move their own garments with a phone tap action instead.
    public func canMove(_ garment: Garment) -> Bool {
        isAdmin || (owns(garment) && canPhoneTap)
    }

    public var showsOutPile: Bool { capabilities.contains(Capability.outState) || hasWearTracking }
    public var showsWearLog: Bool { capabilities.contains(Capability.wearLog) }

    // MARK: v0.3 features, each gated on its capability

    public func has(_ capability: String) -> Bool { capabilities.contains(capability) }
    public var hasWearTracking: Bool { has(Capability.wearTracking) }
    public var hasFit: Bool { has(Capability.fit) }
    /// Suggestions, stats, donate/sell, try-ons and smart add need the wardrobe on too.
    public var hasSuggestions: Bool { wardrobeEnabled && has(Capability.suggestions) }
    /// v0.3.28: "Pick what I'm wearing" and Wearing today.
    public var hasWearingToday: Bool { hasSuggestions && has(Capability.wearingToday) }
    public var hasDonateSell: Bool { wardrobeEnabled && has(Capability.donateSell) }
    public var hasTryons: Bool { wardrobeEnabled && has(Capability.tryons) }
    public var hasSmartAdd: Bool { wardrobeEnabled && has(Capability.smartAdd) }

    /// v0.3.20 (`standby_manual`): "Standby pile" on an active garment that isn't on it yet.
    public func canStandby(_ garment: Garment) -> Bool {
        has(Capability.standbyManual) && garment.lifecycle == Lifecycle.active.rawValue
            && !(garment.isOut && garment.v3.out?.pile == true)
            && allows(.standby(garment.id), garment: garment)
    }
    /// v0.3.29 (`garment_structured`): the garment page's Edit opens the review's pickers.
    /// Admins only: members may change only a size there, which keeps its own editor.
    public func canEditStructured(_ garment: Garment) -> Bool {
        wardrobeEnabled && has(Capability.garmentStructured) && isAdmin && garment.v3.structured != nil
    }
    /// v0.3.20: pick whose closet a closet is (admins).
    public var canAssignClosets: Bool { has(Capability.closetPeople) && isAdmin }

    /// Back to closet / To laundry on an out garment.
    public func canPileAction(_ garment: Garment) -> Bool {
        hasWearTracking && garment.isOut && allows(.pileAction(garment.id, "closet"), garment: garment)
    }

    public func canAnswerFit(_ garment: Garment) -> Bool { hasFit && allows(.fitSkip(garment.id), garment: garment) }
    public func canChangeLifecycle(_ garment: Garment) -> Bool {
        hasDonateSell && allows(.lifecycle(garment.id, .stored), garment: garment)
    }

    public func canReturn(_ garment: Garment) -> Bool { hasTryons && allows(.garmentReturned(garment.id), garment: garment) }
    /// "Tried — returning" on a purchase card. Before 0.3.9 the server files a
    /// card's try-on under the card's person, so an unassigned card must be
    /// assigned first; with `tryon_assign` it asks "Whose was this?".
    public func canTryOnReturn(_ card: PurchaseCard) -> Bool {
        guard hasTryons else { return false }
        if card.owner == nil {
            // Members may only say it was theirs (the server assigns it to them).
            return hasTryonAssign && (isAdmin || owner != nil)
        }
        return allows(.tryonFromCard(card.id), card: card)
    }
    /// 0.3.9: an unassigned card the person could try on once it has an owner.
    public func needsAssignBeforeTryOn(_ card: PurchaseCard) -> Bool {
        hasTryons && card.owner == nil && !hasTryonAssign
    }
    public var hasTryonAssign: Bool { has(Capability.tryonAssign) }
    public func canRefreshFromLink(_ garment: Garment) -> Bool {
        hasSmartAdd && garment.purchase?.productURL != nil && allows(.refreshFromLink(garment.id), garment: garment)
    }

    // MARK: v0.3.7 care, v0.3.8 settings, washer and loads

    public var hasCareSuggest: Bool { has(Capability.careSuggest) }
    /// Wash bin and dry type confirmed one at a time (0.3.8).
    public var hasCareFields: Bool { has(Capability.careFields) }
    public var hasWashSettings: Bool { has(Capability.washSettings) }
    public var hasWasherLink: Bool { has(Capability.washerLink) }
    public var hasLoads: Bool { has(Capability.loads) }
    /// 0.3.9: pause and resume a linked washer (the server's `can_pause` /
    /// `can_resume` say when; `load/pause` is a tap command, so members too).
    public var hasWasherPause: Bool { has(Capability.washerPause) }
    public var hasWasherFallback: Bool { has(Capability.washerFallback) }
    public var hasCleanSensor: Bool { has(Capability.cleanToPutAway) }
    public var canPauseLoads: Bool { hasWasherPause && allows(.loadPause()) }
    /// 0.3.11: Undo after a phone tap takes the learned rule back too.
    public var hasCareUndo: Bool { has(Capability.careUndo) }
    /// 0.3.11: remote start needs an admin's confirmation (`remote_start_allowed`).
    public var hasRemoteStartAdmin: Bool { has(Capability.remoteStartAdmin) }
    /// 0.3.12: the power sensor picker.
    public var hasPowerCandidates: Bool { has(Capability.powerCandidates) }
    public var hasDrySetByHand: Bool { has(Capability.drySetByHand) }
    public var hasCleanCounts: Bool { has(Capability.cleanCounts) }
    public var hasFlow: Bool { has(Capability.flow) }
    public var hasPurchasePrefill: Bool { has(Capability.purchasePrefill) }
    /// 0.3.18: the review's pickers, closet suggestions and care symbols.
    public var hasStructuredReview: Bool { has(Capability.structuredReview) }
    public var hasReviewSuggestions: Bool { has(Capability.reviewSuggestions) }
    public var hasCareSymbols: Bool { has(Capability.careSymbols) }
    /// 0.3.18: "Read the email again" (admins, purchase emails connected).
    public var canRereadPurchases: Bool { isAdmin && has(Capability.purchaseReread) }

    public func canConfirmCare(_ garment: Garment) -> Bool {
        hasCareSuggest && garment.v3.careToConfirm && allows(.careConfirm(garment.id), garment: garment)
    }
    /// Deleting a care rule is the admin's job.
    public var canDeleteCareRules: Bool { hasCareSuggest && isAdmin }
    public var canEditZoneSettings: Bool { hasWashSettings && isAdmin }
    /// v0.3.19: add, rename and delete closets / wash bins (admins).
    public var canManageClosets: Bool { has(Capability.manageClosets) && isAdmin }
    public var canManageBins: Bool { has(Capability.manageBins) && isAdmin }
    /// v0.3.19: the Move row for untagged garments (closets by hand).
    public var hasManageClosets: Bool { has(Capability.manageClosets) }
    public var canSetUpWasher: Bool { hasWasherLink && isAdmin }
    public var canRunLoads: Bool { hasLoads && allows(.loadStart("")) }
    /// "New garment from this" without the Add flow (the server suggests care).
    public func canNewGarmentFromCard(_ card: PurchaseCard) -> Bool {
        hasCareSuggest && allows(.newGarmentFromCard(card.id), card: card)
    }

    /// 0.3.16: the per-card review (its own Review button, photo or title).
    public func canReviewCard(_ card: PurchaseCard) -> Bool {
        hasPurchasePrefill && canNewGarmentFromCard(card)
    }
    /// The review's "Whose is it?" step: admins only (members add for themselves).
    public var reviewAsksOwner: Bool { isAdmin }

    /// Smart add makes untagged garments: admins, or members with an owner.
    public var canSmartAdd: Bool { hasSmartAdd && (isAdmin || owner != nil) }
}
