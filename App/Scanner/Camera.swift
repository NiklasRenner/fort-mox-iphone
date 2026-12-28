import AVFoundation
import SwiftUI

/// The back camera, as upright 1080 x 1920 pictures. You set how it should be; `onSettings` says how it then really is.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Settings: Equatable, Sendable {
        /// 1 is the main lens.
        var zoom = 1.0
        var light = false
    }

    let session = AVCaptureSession()
    /// Called on the pictures' own queue. Pictures that arrive meanwhile are dropped.
    var onPicture: ((CVPixelBuffer) -> Void)?
    /// What the camera does now, and why that isn't what was asked.
    var onSettings: (@Sendable (Settings, _ problem: String?) -> Void)?

    // Separate, so that zoom and light never wait for a picture to be looked at.
    private let control = DispatchQueue(label: "camera", qos: .userInitiated), pictures = DispatchQueue(label: "camera pictures", qos: .userInitiated)
    private var device: AVCaptureDevice?
    /// Only used on `control`, so two changes right after each other both count.
    private var settings = Settings()
    private var watches: [NSKeyValueObservation] = []
    /// Cameras with an ultra wide lens count zoom from that one, so their numbers differ.
    private var mainLens: CGFloat = 1
    private static let lightLevel: Float = 0.5  // full light glares on a sleeve

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw Problem("The camera is off for this app. Turn it on in the iPhone's Settings, under Fort Mox.")
        }
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            control.async {
                do {
                    if self.device == nil { try self.setUp() }
                    self.session.startRunning()
                    self.apply(self.settings)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    /// Turns the light off too.
    func stop() {
        control.async {
            self.session.stopRunning()
            self.settings.light = false
            self.onSettings?(self.settings, nil)
        }
    }

    func change(_ change: @escaping @Sendable (inout Settings) -> Void) {
        control.async {
            var wanted = self.settings
            change(&wanted)
            self.apply(wanted)
        }
    }

    private func setUp() throws {
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        guard let device = kinds.lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first else {
            throw Problem("No camera found.")
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1920x1080
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: pictures)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Problem("The camera can't be used.") }
        session.addInput(input)
        session.addOutput(output)
        output.connection(with: .video)?.videoRotationAngle = 90
        if [.builtInTripleCamera, .builtInDualWideCamera].contains(device.deviceType) {
            mainLens = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat($0.doubleValue) } ?? 1
        }
        try device.lockForConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
        device.unlockForConfiguration()
        self.device = device
        // the phone turns the light off by itself when it gets too hot, or when you leave the app
        watches = [device.observe(\.isTorchActive) { [weak self] _, _ in self?.control.async { self?.tell(nil) } }]
    }

    private func apply(_ wanted: Settings) {
        #if targetEnvironment(simulator)  // which has no camera
        settings = wanted
        onSettings?(settings, nil)
        #else
        guard let device else { return }
        var problem: String?
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.videoZoomFactor = min(max(wanted.zoom * mainLens, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            if !device.hasTorch {
                if wanted.light { problem = "This phone has no light." }
            } else if !wanted.light {
                device.torchMode = .off
            } else if device.isTorchAvailable {
                try device.setTorchModeOn(level: Self.lightLevel)
            } else {
                problem = "The phone is too hot for its light."
            }
        } catch {
            problem = "The camera can't change that now: \(error.localizedDescription)"
        }
        tell(problem)
        #endif
    }

    private func tell(_ problem: String?) {
        guard let device else { return }
        settings = Settings(zoom: device.videoZoomFactor / mainLens, light: device.torchMode == .on)
        onSettings?(settings, problem)
    }

    /// Which lens took the last picture; the phone changes it by itself when a card is close.
    var lens: String { (device?.activePrimaryConstituent ?? device)?.localizedName ?? "?" }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let picture = CMSampleBufferGetImageBuffer(sample) { onPicture?(picture) }
    }

    #if targetEnvironment(simulator)
    /// A picture from elsewhere, treated like the camera's own (SimulatorCheck).
    func show(_ picture: CVPixelBuffer) async {
        nonisolated(unsafe) let picture = picture
        await withCheckedContinuation { done in
            pictures.async {
                self.onPicture?(picture)
                done.resume()
            }
        }
    }
    #endif
}

struct CameraView: UIViewRepresentable {
    let session: AVCaptureSession

    final class Preview: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {}
}
