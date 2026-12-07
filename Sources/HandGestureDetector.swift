import AVFoundation
import Vision
import SwiftUI

enum PageGesture {
    case next, previous
}

struct GestureEvent: Equatable {
    let id: Int
    let gesture: PageGesture
}

/// Watches the front camera with Apple's Vision hand-pose model.
///  • thumb tip touching index tip  → next page
///  • thumb tip touching pinky tip  → previous page
/// After a flip you have to open your hand again before the next one fires.
final class HandGestureDetector: NSObject, ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var handVisible = false
    @Published private(set) var permissionDenied = false
    @Published private(set) var lastEvent: GestureEvent?
    @Published private(set) var readout = ""

    let session = AVCaptureSession()

    /// 0…1 — higher triggers more easily (fingers don't need to be as close).
    var sensitivity: Double = 0.5
    /// Publish live finger distances so the user can tune sensitivity.
    var showReadout = false

    private let sessionQueue = DispatchQueue(label: "gesture.session")
    private let videoQueue = DispatchQueue(label: "gesture.video", qos: .userInitiated)
    private let handRequest: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        return request
    }()

    // Touched only on videoQueue.
    private var configured = false
    private var frameCounter = 0
    private var nextStreak = 0
    private var previousStreak = 0
    private var armed = true
    private var lastFire = Date.distantPast
    private var missingFrames = 0

    // Touched only on main.
    private var eventCounter = 0

    // MARK: Start / stop

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.startSession()
                } else {
                    DispatchQueue.main.async { self.permissionDenied = true }
                }
            }
        default:
            permissionDenied = true
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async {
                self.isRunning = false
                self.handVisible = false
            }
        }
    }

    private func startSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                guard self.configureSession() else { return }
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async {
                self.isRunning = true
                self.permissionDenied = false
            }
        }
    }

    private func configureSession() -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else { return false }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        return true
    }

    // MARK: Gesture logic (videoQueue)

    private func process(indexRatio: CGFloat, pinkyRatio: CGFloat) {
        missingFrames = 0
        let touch = CGFloat(0.2 + 0.25 * sensitivity)   // 0.20 … 0.45 of palm length
        let open = touch * 1.8

        let isNext = indexRatio < touch && pinkyRatio > open
        let isPrevious = pinkyRatio < touch && indexRatio > open
        nextStreak = isNext ? nextStreak + 1 : 0
        previousStreak = isPrevious ? previousStreak + 1 : 0

        if !armed && indexRatio > open && pinkyRatio > open {
            armed = true
        }

        var fired: PageGesture?
        if armed && Date().timeIntervalSince(lastFire) > 0.6 {
            if nextStreak >= 2 {
                fired = .next
            } else if previousStreak >= 2 {
                fired = .previous
            }
        }
        if fired != nil {
            armed = false
            lastFire = Date()
            nextStreak = 0
            previousStreak = 0
        }

        let text: String? = showReadout
            ? String(format: "idx %.2f  pky %.2f  ≤%.2f", indexRatio, pinkyRatio, touch)
            : nil
        DispatchQueue.main.async {
            if !self.handVisible { self.handVisible = true }
            if let text { self.readout = text }
            if let fired {
                self.eventCounter += 1
                self.lastEvent = GestureEvent(id: self.eventCounter, gesture: fired)
            }
        }
    }

    private func handLost() {
        nextStreak = 0
        previousStreak = 0
        missingFrames += 1
        if missingFrames == 4 {
            armed = true
            DispatchQueue.main.async {
                self.handVisible = false
                if self.showReadout { self.readout = "no hand" }
            }
        }
    }
}

extension HandGestureDetector: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // ~15 fps is plenty and saves battery.
        frameCounter &+= 1
        if frameCounter % 2 == 1 { return }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([handRequest])
        } catch {
            return
        }

        guard
            let observation = handRequest.results?.first,
            let points = try? observation.recognizedPoints(.all)
        else {
            handLost()
            return
        }

        // Convert to pixel space so distances aren't skewed by the 4:3 frame.
        func location(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let point = points[joint], point.confidence > 0.3 else { return nil }
            return CGPoint(x: point.location.x * width, y: point.location.y * height)
        }

        guard
            let thumbTip = location(.thumbTip),
            let wrist = location(.wrist),
            let middleKnuckle = location(.middleMCP)
        else {
            handLost()
            return
        }

        // Palm length is the yardstick, so it works near or far from the camera.
        let palm = hypot(wrist.x - middleKnuckle.x, wrist.y - middleKnuckle.y)
        guard palm > 8 else {
            handLost()
            return
        }

        func ratio(_ tip: CGPoint?) -> CGFloat {
            guard let tip else { return 9 }
            return hypot(thumbTip.x - tip.x, thumbTip.y - tip.y) / palm
        }

        process(indexRatio: ratio(location(.indexTip)), pinkyRatio: ratio(location(.littleTip)))
    }
}

// MARK: - Camera preview

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard
                let connection = previewLayer.connection,
                connection.isVideoOrientationSupported,
                let orientation = window?.windowScene?.interfaceOrientation
            else { return }
            switch orientation {
            case .landscapeLeft: connection.videoOrientation = .landscapeLeft
            case .landscapeRight: connection.videoOrientation = .landscapeRight
            case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
            default: connection.videoOrientation = .portrait
            }
        }
    }
}
