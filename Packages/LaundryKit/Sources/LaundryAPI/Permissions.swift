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
             "garment/wear", "garment/wear_undo": .own
        // v0.2.6 "purchase" policy: members match and dismiss cards assigned to them.
        case "purchases/match", "purchases/dismiss": .assigned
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

    public var showsOutPile: Bool { capabilities.contains(Capability.outState) }
    public var showsWearLog: Bool { capabilities.contains(Capability.wearLog) }
}
