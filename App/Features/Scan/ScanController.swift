import Foundation
import LaundryAPI
import NFC
import Observation
import Store

/// "Scan with iPhone": read a tag → `laundry_hub/tap` → Add (unknown) or the
/// action sheet (known). Continuous mode restarts the session after each tag.
@MainActor
@Observable
final class ScanController {
    /// The garment sheet after a known tag.
    var outcome: TapOutcome?
    var isScanning = false
    var message: String?
    /// Garments tapped in this continuous session (shown in the sheet).
    var sessionCount = 0
    /// v0.2.8: an unknown tag to add or link to an untagged garment.
    var unknownTag: String?

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var reader: (any TagReading)? = ScanController.makeReader()

    private static func makeReader() -> (any TagReading)? {
        #if canImport(CoreNFC) && os(iOS) && !targetEnvironment(simulator)
        return TagReader()
        #else
        return nil
        #endif
    }

    var isAvailable: Bool { reader?.isAvailable ?? false }

    /// The Scan intent / Control Center control asked for a scan.
    func checkPendingRequest() {
        let defaults = SharedConfig.defaults
        guard let requested = defaults.object(forKey: SharedConfig.scanRequestKey) as? Date else { return }
        defaults.removeObject(forKey: SharedConfig.scanRequestKey)
        if Date().timeIntervalSince(requested) < 60 { start() }
    }

    func start() {
        guard let model, model.phase == .signedIn else { return }
        guard let reader, reader.isAvailable else {
            message = "This iPhone can't read NFC tags. Enter the tag ID in Add instead."
            return
        }
        guard !isScanning else { return }
        isScanning = true
        sessionCount = 0
        let continuous = model.settings.continuousScan
        reader.begin(
            prompt: continuous ? "Hold garments near the top of your iPhone, one at a time." : "Hold the garment's tag near the top of your iPhone.",
            continuous: continuous,
            onTag: { [weak self] uid in await self?.handle(uid: uid, continuous: continuous) ?? false },
            onEnd: { [weak self] end in
                self?.isScanning = false
                if case .failed(let text) = end { self?.message = text }
            }
        )
    }

    /// App going to the background: iOS invalidates NFC sessions anyway; end ours
    /// cleanly so nothing touches a dead session on wake.
    func cancel() {
        guard isScanning else { return }
        reader?.finish(message: nil)
        isScanning = false
    }

    /// Process one UID (also used by "Enter tag ID" and tests).
    @discardableResult
    func handle(uid raw: String, continuous: Bool = false) async -> Bool {
        guard let model, let engine = model.engine, let uid = Optional(TagUID.normalize(raw) ?? raw) else { return false }
        // Scan inside "Add a garment": the tag is for the new garment, not a tap
        // (the Add sheet says if it's already on one).
        if model.router.addRequest != nil {
            reader?.finish(message: "Tag read")
            model.router.add(uid: uid)
            return false
        }
        reader?.setMessage("Looking up…")
        let result = await engine.tap(uid: uid)
        // v0.2.8: this tap completed an "Attach tag" waiting on a garment.
        if result.linked, let garment = result.garment {
            model.attachFinished(garment.id)
            reader?.finish(message: "Tag attached to \(garment.name)")
            model.store.addBanner(Banner(kind: .info, message: "Tag attached to \(garment.name)"))
            return false
        }
        guard let garment = result.garment else {
            reader?.finish(message: "New tag")
            if model.permissions.hasUntagged && !result.offline {
                unknownTag = uid  // New garment, or link to an untagged one
            } else if model.permissions.canCreateGarments {
                model.router.add(uid: uid)
            } else {
                message = "That tag isn't on one of your garments."
            }
            return false
        }
        sessionCount += 1
        if let action = defaultAction(for: garment, in: result.actions) {
            engine.applyTap(uid: uid, action: action)
            let title = action.title(zones: Array(model.store.state.zones.values))
            if continuous {
                reader?.setMessage("\(garment.name): \(title). Next garment…")
                return true
            }
            reader?.finish(message: "\(garment.name): \(title)")
            message = "\(garment.name) — \(title)"
            return false
        }
        if continuous {
            // Show the sheet for this one; the session continues behind it.
            outcome = result
            reader?.setMessage("\(garment.name). Choose an action on screen, or tap the next garment.")
            return true
        }
        reader?.finish(message: garment.name)
        outcome = result
        return false
    }

    func choose(_ action: TapAction) {
        guard let outcome, let engine = model?.engine else { return }
        engine.applyTap(uid: outcome.uid, action: action)
        self.outcome = nil
    }

    func done() {
        reader?.finish(message: sessionCount > 0 ? "Done — \(sessionCount) garment\(sessionCount == 1 ? "" : "s")" : nil)
        isScanning = false
        outcome = nil
    }

    private func defaultAction(for garment: Garment, in actions: [TapAction]) -> TapAction? {
        guard let setting = model?.settings.defaultTapAction, !setting.isEmpty else { return nil }
        if setting.contains(":") { return actions.first { $0.id == setting } }
        return actions.first { $0.kind == setting }
    }
}
