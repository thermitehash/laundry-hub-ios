import AVFoundation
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
        .task { await run() }
        .onDisappear { camera.stop() }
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
                    Text(match?.label ?? "Point at the garment")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Hub.ink)
                    Text("Fill the square with the fabric, in good light.")
                        .font(.footnote).foregroundStyle(Hub.muted)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("color-camera-match")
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
        camera.start()
        for await rgb in camera.colors {
            guard let found = vocab.nearestColor(red: rgb.red, green: rgb.green, blue: rgb.blue) else { continue }
            if found != match {
                match = found
                // Spoken when it changes, at most every 1.5 s so it doesn't talk over itself.
                if Date.now.timeIntervalSince(spokenAt) > 1.5 {
                    spokenAt = .now
                    AccessibilityNotification.Announcement(found.label).post()
                }
            }
        }
    }
}

/// The back camera's frames, averaged over the middle of the picture.
final class ColorCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct RGB: Sendable { var red: Double; var green: Double; var blue: Double }

    let session = AVCaptureSession()
    let colors: AsyncStream<RGB>
    private let continuation: AsyncStream<RGB>.Continuation
    private let queue = DispatchQueue(label: "com.thermitehash.laundryhub.colorcamera")
    private var configured = false
    private var lastSent = Date.distantPast

    override init() {
        (colors, continuation) = AsyncStream.makeStream(of: RGB.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    static func allowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    func start() {
        queue.async { [self] in
            if !configured {
                configured = true
                session.beginConfiguration()
                session.sessionPreset = .medium
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                    session.addInput(input)
                }
                let output = AVCaptureVideoDataOutput()
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                if session.canAddOutput(output) { session.addOutput(output) }
                session.commitConfiguration()
            }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            continuation.finish()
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
        continuation.yield(RGB(red: sum.0 / count, green: sum.1 / count, blue: sum.2 / count))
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
