import AVFoundation
import SwiftUI

/// The back camera, as upright 1080 x 1920 pictures.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    /// Called on the camera's queue. Pictures that arrive meanwhile are dropped.
    var onPicture: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "camera", qos: .userInitiated)
    private var device: AVCaptureDevice?

    /// Zoom 1 is the main lens. Cameras with an ultra wide lens count from that one, so their numbers differ.
    private var mainLens: CGFloat = 1

    func start(zoom: CGFloat) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw Problem(errorDescription: "The camera is off for this app. Turn it on in Settings > Fort Mox test.")
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    if self.device == nil { try self.setUp() }
                    self.setZoomNow(zoom)
                    self.session.startRunning()
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    func setZoom(_ zoom: CGFloat) { queue.async { self.setZoomNow(zoom) } }

    func setLight(_ on: Bool) {
        change { $0.hasTorch ? ($0.torchMode = on ? .on : .off) : () }
    }

    private func setUp() throws {
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        guard let device = kinds.lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first else {
            throw Problem(errorDescription: "No camera found.")
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1920x1080
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Problem(errorDescription: "The camera can't be used.") }
        session.addInput(input)
        session.addOutput(output)
        output.connection(with: .video)?.videoRotationAngle = 90
        if [.builtInTripleCamera, .builtInDualWideCamera].contains(device.deviceType) {
            mainLens = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat($0.doubleValue) } ?? 1
        }
        self.device = device
        try device.lockForConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
        device.unlockForConfiguration()
    }

    private func setZoomNow(_ zoom: CGFloat) {
        guard let device else { return }
        try? device.lockForConfiguration()
        device.videoZoomFactor = min(max(zoom * mainLens, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        device.unlockForConfiguration()
    }

    private func change(_ work: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let device = self.device, (try? device.lockForConfiguration()) != nil else { return }
            work(device)
            device.unlockForConfiguration()
        }
    }

    /// Which lens took the last picture; the phone changes it by itself when a card is close.
    var lens: String { (device?.activePrimaryConstituent ?? device)?.localizedName ?? "?" }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let picture = CMSampleBufferGetImageBuffer(sample) { onPicture?(picture) }
    }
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
