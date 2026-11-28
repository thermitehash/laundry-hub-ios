import Foundation

/// Reads garment tags with the iPhone, like a closet station. Never writes:
/// only `NFCTagReaderSession` with ISO 14443 polling, and the app only has the
/// `TAG` reader-session format (no NDEF write entitlement).
@MainActor
public protocol TagReading: AnyObject {
    var isAvailable: Bool { get }
    /// Start a session. `onTag` gets each UID; return true to keep reading
    /// (continuous mode restarts polling after each tag).
    func begin(prompt: String, continuous: Bool, onTag: @escaping @MainActor (String) async -> Bool,
               onEnd: @escaping @MainActor (TagReaderEnd) -> Void)
    func setMessage(_ message: String)
    func finish(message: String?)
}

public enum TagReaderEnd: Sendable, Equatable {
    case done, cancelled, timedOut, failed(String)
}

#if canImport(CoreNFC) && os(iOS)
import CoreNFC

@MainActor
public final class TagReader: NSObject, TagReading {
    private var session: NFCTagReaderSession?
    private var continuous = false
    private var onTag: (@MainActor (String) async -> Bool)?
    private var onEnd: (@MainActor (TagReaderEnd) -> Void)?
    private var idleTask: Task<Void, Never>?
    private var ended = false
    /// Continuous mode ends after this long without a tap.
    public var idleTimeout: Duration = .seconds(60)

    override public init() {}

    public var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    public func begin(prompt: String, continuous: Bool, onTag: @escaping @MainActor (String) async -> Bool,
                      onEnd: @escaping @MainActor (TagReaderEnd) -> Void) {
        guard isAvailable else {
            onEnd(.failed("This iPhone can't read NFC tags."))
            return
        }
        // Never reuse a session: a suspended app's session is invalid on wake.
        if let old = session {
            ended = true
            old.invalidate()
            self.session = nil
        }
        self.continuous = continuous
        self.onTag = onTag
        self.onEnd = onEnd
        ended = false
        let session = NFCTagReaderSession(pollingOption: .iso14443, delegate: self, queue: .main)
        session?.alertMessage = prompt
        self.session = session
        session?.begin()
        armIdleTimer()
    }

    public func setMessage(_ message: String) { session?.alertMessage = message }

    public func finish(message: String?) {
        idleTask?.cancel()
        if let message { session?.alertMessage = message }
        session?.invalidate()
        end(.done)
    }

    private func armIdleTimer() {
        idleTask?.cancel()
        guard continuous else { return }
        let timeout = idleTimeout
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            self.session?.invalidate(errorMessage: "Stopped after a minute without a tap.")
            self.end(.timedOut)
        }
    }

    private func end(_ reason: TagReaderEnd) {
        guard !ended else { return }
        ended = true
        idleTask?.cancel()
        session = nil
        onEnd?(reason)
    }

    /// Only the live, un-ended session may be restarted or invalidated.
    private func isCurrent(_ session: NFCTagReaderSession) -> Bool { !ended && self.session === session }

    fileprivate func handle(_ uid: String, session: NFCTagReaderSession) async {
        let keepGoing = await onTag?(uid) ?? false
        guard isCurrent(session) else { return }  // invalidated meanwhile (app backgrounded)
        if keepGoing && continuous {
            armIdleTimer()
            try? await Task.sleep(for: .milliseconds(900))  // let the tag leave the field
            guard isCurrent(session) else { return }
            session.restartPolling()
        } else {
            session.invalidate()
            end(.done)
        }
    }
}

extension TagReader: NFCTagReaderSessionDelegate {
    nonisolated public func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    nonisolated public func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: any Error) {
        let code = (error as? NFCReaderError)?.code
        MainActor.assumeIsolated {
            switch code {
            case .readerSessionInvalidationErrorUserCanceled: self.end(.cancelled)
            case .readerSessionInvalidationErrorSessionTimeout: self.end(.timedOut)
            case .readerSessionInvalidationErrorFirstNDEFTagRead: self.end(.done)
            default: self.end(self.ended ? .done : .failed(error.localizedDescription))
            }
        }
    }

    nonisolated public func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        // NTAG213 garment tags appear as MIFARE (Ultralight family).
        let uid: String? = switch tags.first {
        case .miFare(let tag)?: TagUID.format(tag.identifier)
        case .iso7816(let tag)?: TagUID.format(tag.identifier)
        case .iso15693(let tag)?: TagUID.format(tag.identifier)
        default: nil
        }
        nonisolated(unsafe) let session = session
        MainActor.assumeIsolated {
            guard let uid else {
                guard self.isCurrent(session) else { return }
                session.alertMessage = "That isn't a laundry tag. Try another."
                session.restartPolling()
                return
            }
            // Read the UID only: connecting isn't needed for the identifier.
            Task { @MainActor in await self.handle(uid, session: session) }
        }
    }
}
#endif
