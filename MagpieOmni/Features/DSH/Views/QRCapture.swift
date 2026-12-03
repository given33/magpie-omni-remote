import AVFoundation
import SwiftUI
import CoreImage

/// AVFoundation QR reader. Works on every iPhone that runs iOS 17 (VisionKit's
/// DataScanner needs an A12 and adds nothing for a single QR code).
final class QRCapture: NSObject, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, ObservableObject, @unchecked Sendable {
    enum Availability: Equatable { case unknown, ready, denied, noCamera }

    @MainActor @Published private(set) var preview: CGImage?
    private let imageContext = CIContext()
    private var lastFrame = CMTime.invalid
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.dshmobile.scanner")
    private var configured = false
    private var last: (value: String, at: Date)?
    /// Called on the main actor for each new code (the same code is ignored for 2 s).
    var onCode: (@MainActor (String) -> Void)?

    static var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }
    static var hasTorch: Bool { AVCaptureDevice.default(for: .video)?.hasTorch == true }

    /// Ask for camera access if needed.
    static func requestAvailability() async -> Availability {
        guard hasCamera else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .ready
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
        default: return .denied
        }
    }

    func start() {
        queue.async { [self] in
            if !configured { configure(); configured = true }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    func setTorch(_ on: Bool) {
        queue.async {
            guard let device = AVCaptureDevice.default(for: .video), device.hasTorch,
                  (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
        }
        let video = AVCaptureVideoDataOutput()
        video.alwaysDiscardsLateVideoFrames = true
        if session.canAddOutput(video) {
            session.addOutput(video)
            video.setSampleBufferDelegate(self, queue: queue)
            if let connection = video.connection(with: .video), connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        }
        session.commitConfiguration()
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            device.unlockForConfiguration()
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let value = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        if let last, last.value == value, Date().timeIntervalSince(last.at) < 2 { return }
        last = (value, Date())
        MainActor.assumeIsolated { onCode?(value) }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard !lastFrame.isValid || CMTimeGetSeconds(now - lastFrame) >= 0.1,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        guard let frame = imageContext.createCGImage(image, from: image.extent) else { return }
        Task { @MainActor in self.preview = frame }
    }
}

struct QRPreview: View {
    @ObservedObject var capture: QRCapture
    var body: some View {
        GeometryReader { bounds in
            if let frame = capture.preview {
                Image(decorative: frame, scale: 1).resizable().scaledToFill()
                    .frame(width: bounds.size.width, height: bounds.size.height).clipped()
            }
        }.accessibilityHidden(true)
    }
}
