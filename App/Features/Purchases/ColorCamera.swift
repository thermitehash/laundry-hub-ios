import AVFoundation
import HAClient
import SwiftUI

/// 1.11: match a garment's color with the live camera, for anyone who can't
/// tell colors apart. The middle of the picture is read a few times a second and
/// matched to the nearest core color or shade; its name is shown large and
/// spoken by VoiceOver when it changes. Nothing is recorded or sent anywhere.
struct ColorCameraSheet: View {
    let vocab: ReviewVocabulary
    let onUse: (ColorMatch) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var camera = ColorCamera()
    @State private var match: ColorMatch?
    @State private var denied = false
    /// Why there's no picture (the camera failed, was interrupted or sent nothing), shown in the panel.
    @State private var problem: String?
    /// Bumped by Try again: restarts the camera's task.
    @State private var attempt = 0
    @State private var spokenAt = Date.distantPast

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if denied {
                    ContentUnavailableView("Camera is off for Laundry Hub", systemImage: "camera.fill",
                                           description: Text("Turn it on in Settings › Laundry Hub › Camera, or pick a photo instead."))
                        .foregroundStyle(.white)
                } else {
                    CameraPreview(session: camera.session).ignoresSafeArea()
                        .accessibilityHidden(true)
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(.white, lineWidth: 3)
                        .frame(width: 110, height: 110)
                        .shadow(color: .black.opacity(0.6), radius: 3)
                        .accessibilityHidden(true)
                }
                VStack {
                    Spacer()
                    panel
                }
            }
            .navigationTitle("Match a color")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("color-camera-cancel")
                }
            }
        }
        // The camera runs exactly as long as this task: SwiftUI cancels it when the sheet goes away,
        // and Try again restarts it. (1.11 (14) stopped it from onDisappear, which could end the
        // stream for good and leave a black picture.)
        .task(id: attempt) { await run() }
        .accessibilityIdentifier("color-camera")
    }

    private var panel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(match.flatMap(hex).map { Color(hexString: $0) } ?? .gray)
                    .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 2))
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem == nil ? (match?.label ?? "Point at the garment") : "No picture from the camera")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Hub.ink)
                    Text(problem ?? "Fill the square with the fabric, in good light.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("color-camera-match")
            if problem != nil {
                Button("Try again") { problem = nil; attempt += 1 }
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("color-camera-retry")
            }
            Button {
                if let match { onUse(match) }
                dismiss()
            } label: {
                Text(match.map { "Use \($0.label)" } ?? "Use this color")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled(match == nil)
            .accessibilityIdentifier("color-camera-use")
        }
        .padding(Hub.Space.s4)
        .background(Hub.card, in: RoundedRectangle(cornerRadius: Hub.radiusCard))
        .padding(Hub.Space.s4)
    }

    private func hex(_ match: ColorMatch) -> String? {
        guard let family = vocab.family(match.family) else { return nil }
        return family.shades.first { $0.key == match.shade }?.hex ?? family.hex
    }

    private func run() async {
        guard await ColorCamera.allowed() else {
            denied = true
            return
        }
        let camera = camera
        let events = camera.start()
        // No picture within 4 s: say so instead of showing black forever.
        let watchdog = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, problem == nil else { return }
            Diagnostics.shared.log("camera", "no frames after 4 s", level: .warning)
            problem = "The camera didn't send a picture. Try again, or use From a photo."
        }
        defer { watchdog.cancel() }
        await withTaskCancellationHandler {
            for await event in events {
                switch event {
                case .frame(let rgb):
                    watchdog.cancel()
                    problem = nil
                    guard let found = vocab.nearestColor(red: rgb.red, green: rgb.green, blue: rgb.blue),
                          found != match else { continue }
                    match = found
                    // Spoken when it changes, at most every 1.5 s so it doesn't talk over itself.
                    if Date.now.timeIntervalSince(spokenAt) > 1.5 {
                        spokenAt = .now
                        AccessibilityNotification.Announcement(found.label).post()
                    }
                case .problem(let text):
                    watchdog.cancel()
                    problem = text
                case .resumed:
                    problem = nil
                }
            }
        } onCancel: {
            camera.stop()
        }
    }
}

/// The back camera's frames, averaged over the middle of the picture.
final class ColorCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct RGB: Sendable { var red: Double; var green: Double; var blue: Double }
    enum Event: Sendable { case frame(RGB), problem(String), resumed }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.thermitehash.laundryhub.colorcamera")
    // Touched only on `queue`.
    private var continuation: AsyncStream<Event>.Continuation?
    private var configured = false
    private var lastSent = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
                self?.report("The camera stopped: \(error?.localizedDescription ?? "unknown error").")
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] note in
                let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                self?.report(ColorCamera.interruption(raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))))
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                Diagnostics.shared.log("camera", "interruption ended")
                queue.async { self.continuation?.yield(.resumed) }
            },
        ]
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    static func allowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Starts the camera and returns this run's events; `stop()` ends them.
    func start() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(4))
        queue.async { [self] in
            self.continuation?.finish()
            self.continuation = continuation
            if !configured {
                if let failure = configure() {
                    Diagnostics.shared.log("camera", failure, level: .error)
                    continuation.yield(.problem(failure))
                    return
                }
                configured = true
            }
            if !session.isRunning { session.startRunning() }
            Diagnostics.shared.log("camera", "running: \(session.isRunning)")
            if !session.isRunning { continuation.yield(.problem("The camera didn't start. Try again, or use From a photo.")) }
        }
        return stream
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            continuation?.finish()
            continuation = nil
        }
    }

    /// Sets up the back camera and the frame output; returns why it couldn't.
    private func configure() -> String? {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video) else {
            return "This iPhone has no camera Laundry Hub can use."
        }
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            return "The camera couldn't open: \(error.localizedDescription)"
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return "The camera is in use. Close other camera screens and try again." }
        session.addInput(input)
        if session.canSetSessionPreset(.medium) { session.sessionPreset = .medium }
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return "The camera couldn't send pictures to Laundry Hub." }
        session.addOutput(output)
        Diagnostics.shared.log("camera", "configured \(device.localizedName)")
        return nil
    }

    private func report(_ text: String) {
        Diagnostics.shared.log("camera", text, level: .warning)
        queue.async { [self] in continuation?.yield(.problem(text)) }
    }

    private static func interruption(_ reason: AVCaptureSession.InterruptionReason?) -> String {
        switch reason {
        case .videoDeviceInUseByAnotherClient: "Another app is using the camera. Close it and try again."
        case .videoDeviceNotAvailableWithMultipleForegroundApps: "The camera can't run while another app is on screen."
        case .videoDeviceNotAvailableDueToSystemPressure: "The iPhone is too warm for the camera right now."
        default: "The camera was interrupted. Try again, or use From a photo."
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Four readings a second is plenty to read and hear.
        guard Date.now.timeIntervalSince(lastSent) > 0.25, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastSent = .now
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let side = min(width, height) / 6
        let x0 = (width - side) / 2, y0 = (height - side) / 2
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var sum = (0.0, 0.0, 0.0), count = 0.0
        for y in stride(from: y0, to: y0 + side, by: 3) {
            for x in stride(from: x0, to: x0 + side, by: 3) {
                let p = pixels + y * row + x * 4  // BGRA
                sum.0 += Double(p[2]); sum.1 += Double(p[1]); sum.2 += Double(p[0])
                count += 1
            }
        }
        guard count > 0 else { return }
        continuation?.yield(.frame(RGB(red: sum.0 / count, green: sum.1 / count, blue: sum.2 / count)))
    }
}

/// The camera picture behind the square.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }  // swiftlint:disable:this force_cast
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
