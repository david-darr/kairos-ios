import AVFoundation
import CoreImage
import Observation
import SwiftUI
import UIKit

// Live video in a call (Call B's + menu). As the desktop does with a shared screen, nothing is watched like a film: one
// still picture is taken when the person has finished speaking, sent for that turn only, and kept nowhere. The camera
// runs only while its picture is on the call screen; leaving the screen turns it off.
//
// Offered only by a desktop that says it takes a phone's camera (`call_live_video` in GET /api/agent-calls/features):
// its model is told the picture is a camera's, not a shared screen.

extension APIClient {
    /// nil on a desktop without the route.
    func callFeatures() async throws -> CallFeaturesDTO? {
        try await APIClient.unlessMissing { try await callJSON(try callRequest("GET", "/api/agent-calls/features", timeout: 15)) }
    }

    /// POST .../screen: the one picture the next turn may look at. The first one turns sharing on.
    func callShowFrame(_ callID: String, jpeg: Data) async throws {
        _ = try await send(try callRequest("POST", "/api/agent-calls/\(callID)/screen", json: CallShare.body(jpeg), timeout: 6))
    }

    /// DELETE .../screen: sharing is off, and a picture still held is dropped.
    func callStopShowing(_ callID: String) async throws {
        _ = try await send(try callRequest("DELETE", "/api/agent-calls/\(callID)/screen", timeout: 10))
    }
}

/// The camera of a call: off until the person turns it on, and off again with Stop, with the call, or when the call
/// screen or the app goes away.
@Observable
final class CallShare {
    /// The desktop takes a phone's camera in a call.
    var offered = false
    private(set) var isOn = false
    private(set) var front = false
    /// Why the camera did not come on, until it does.
    private(set) var note: String?
    @ObservationIgnored let camera: CallEye

    /// The notice is up: nothing has been turned on or sent yet.
    var asking = false
    /// Whether this phone has said yes to it, kept in `memory`.
    @ObservationIgnored private let memory: UserDefaults
    static let agreedKey = "callCameraAgreed"
    static let noticeTitle = "Show your camera in this call?"
    static let notice = "Each time you finish speaking, one picture from your camera goes to your desktop and to the model that answers. No picture is kept. Stop ends it at any time."

    init(camera: CallEye = CallCamera(), memory: UserDefaults = .standard) {
        self.camera = camera
        self.memory = memory
    }

    /// Live video was picked. The first time, what leaves the phone is said before anything is turned on.
    func begin() async {
        guard offered, !isOn else { return }
        guard memory.bool(forKey: Self.agreedKey) else { asking = true; return }
        await start()
    }

    func agree() async {
        asking = false
        guard offered else { return }
        memory.set(true, forKey: Self.agreedKey)
        await start()
    }

    /// The desktop takes at most 2,400,000 characters; a picture this size is well under.
    nonisolated static let maxSide: CGFloat = 1280
    nonisolated static let quality: CGFloat = 0.7

    nonisolated static func body(_ jpeg: Data) -> [String: Any] {
        ["frame": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "source": "camera"]
    }

    /// A camera frame arrives lying on its side: which way up it was taken, from the angle that levels it.
    nonisolated static func upright(_ angle: CGFloat) -> CGImagePropertyOrientation {
        switch Int(angle.rounded()) {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    /// The same shape, never larger than `maxSide` on its long side.
    nonisolated static func fitted(_ size: CGSize) -> CGSize {
        let long = max(size.width, size.height)
        guard long > maxSide else { return size }
        return CGSize(width: (size.width * maxSide / long).rounded(), height: (size.height * maxSide / long).rounded())
    }

    /// Turns the camera on, or says in one sentence why it cannot. Never before the notice was agreed to.
    private func start() async {
        guard offered, !isOn, memory.bool(forKey: Self.agreedKey) else { return }
        guard await camera.allowed() else {
            note = "Kairos may not use the camera. Turn it on in Settings, under Kairos."
            return
        }
        let started = await camera.start(front: front)
        // The call may have ended while the person was asked.
        guard offered else { return camera.stop() }
        note = started ? nil : "The camera could not start."
        withAnimation(Motion.snappy) { isOn = started }
    }

    func flip() async {
        guard isOn else { return }
        front.toggle()
        _ = await camera.start(front: front)
    }

    /// `tell` lets the desktop drop what it holds; not needed when the call itself is over.
    func stop(tell callID: String?, client: APIClient?) {
        note = nil
        asking = false
        guard isOn else { return }
        withAnimation(Motion.snappy) { isOn = false }
        front = false
        camera.stop()
        if let callID, let client { Task { try? await client.callStopShowing(callID) } }
    }

    /// Before the person's words go out: how it looks right now. A picture that does not arrive never holds up the words.
    func beforeTurn(_ callID: String, client: APIClient) async {
        guard isOn, let jpeg = await camera.still(), isOn else { return }
        do {
            try await client.callShowFrame(callID, jpeg: jpeg)
        } catch {
            guard isOn, let why = Self.refused(error) else { return }
            // The desktop takes no picture from this phone in this call: the camera must not look as if it is seen.
            stop(tell: callID, client: client)
            note = why
        }
    }

    /// Why the desktop will take no more pictures, or nil when only this one was lost. call_routes.py: 404 the feature is
    /// off, 403 not this phone, 422 not a picture it takes. 429 (two a second at most) and no answer pass.
    nonisolated static func refused(_ error: Error) -> String? {
        guard case APIError.server(let status, let detail) = error, [403, 404, 422].contains(status) else { return nil }
        return "Your camera is off. " + (detail.isEmpty ? "Your desktop did not take its picture." : detail)
    }
}

/// What a call can look through: the phone's camera, or a made-up one in the checks.
protocol CallEye: AnyObject {
    func allowed() async -> Bool
    func start(front: Bool) async -> Bool
    func stop()
    func still() async -> Data?
    /// The moving picture for the person's own screen.
    var picture: AnyView { get }
}

/// The phone's camera, with no sound of its own: the call's microphone and audio session are never touched.
final class CallCamera: CallEye {
    private let work = CallCameraWork()

    func allowed() async -> Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { return false }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    func start(front: Bool) async -> Bool { await work.start(front: front) }
    func stop() { work.stop() }
    func still() async -> Data? { await work.still() }
    var picture: AnyView { AnyView(CallCameraPicture(session: work.session)) }
}

/// The capture session on its own queue. It keeps only the newest frame, and turns it into a JPEG when asked.
nonisolated private final class CallCameraWork: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kairos.call.camera")
    private let output = AVCaptureVideoDataOutput()
    private let context = CIContext()
    private var newest: CVPixelBuffer?
    /// How the phone or iPad is held, so the picture goes out upright.
    private var turn: AVCaptureDevice.RotationCoordinator?

    func start(front: Bool) async -> Bool {
        await withCheckedContinuation { done in
            queue.async {
                self.newest = nil
                self.session.beginConfiguration()
                self.session.automaticallyConfiguresApplicationAudioSession = false
                self.session.sessionPreset = .hd1280x720
                self.session.inputs.forEach(self.session.removeInput)
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
                      let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    done.resume(returning: false)
                    return
                }
                self.session.addInput(input)
                if self.session.outputs.isEmpty, self.session.canAddOutput(self.output) {
                    self.output.alwaysDiscardsLateVideoFrames = true
                    self.output.setSampleBufferDelegate(self, queue: self.queue)
                    self.session.addOutput(self.output)
                }
                self.turn = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                self.session.commitConfiguration()
                if !self.session.isRunning { self.session.startRunning() }
                done.resume(returning: self.session.isRunning)
            }
        }
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
            self.newest = nil
        }
    }

    func still() async -> Data? {
        await withCheckedContinuation { done in
            queue.async {
                guard let frame = self.newest else { return done.resume(returning: nil) }
                var image = CIImage(cvPixelBuffer: frame).oriented(CallShare.upright(self.turn?.videoRotationAngleForHorizonLevelCapture ?? 90))
                let size = CallShare.fitted(image.extent.size)
                if size != image.extent.size {
                    let scale = size.width / image.extent.width
                    image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                }
                let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): CallShare.quality]
                done.resume(returning: self.context.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(), options: options))
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        newest = CMSampleBufferGetImageBuffer(sampleBuffer)
    }
}

private struct CallCameraPicture: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Host, context: Context) {}

    final class Host: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let device = (preview.session?.inputs.first as? AVCaptureDeviceInput)?.device, let connection = preview.connection else { return }
            let angle = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview).videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }
}

// MARK: On the call screen

extension View {
    /// The notice before the first picture leaves the phone.
    func callCameraNotice(_ share: CallShare) -> some View {
        alert(CallShare.noticeTitle, isPresented: Binding(get: { share.asking }, set: { if !$0 { share.asking = false } })) {
            Button("Show camera") { Task { await share.agree() } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(CallShare.notice)
        }
    }
}

/// The person's own camera on the call screen, with what it means said plainly, a way to turn it round, and Stop.
struct CallShareTile: View {
    let share: CallShare
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            share.camera.picture
                .frame(width: 72, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Kairos can see your camera").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                Text("One picture each time you finish speaking. None are kept.")
                    .font(KFont.ui(13)).foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    PillButton(title: "Stop", action: stop)
                    GlassIconButton(symbol: "arrow.triangle.2.circlepath.camera", label: "Turn the camera round") {
                        Haptics.tap()
                        Task { await share.flip() }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .kCard(radius: Radius.card, raised: true)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
