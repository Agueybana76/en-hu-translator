import AVFoundation
import Observation
import SwiftUI
import TranslatorCore

struct QRScannerView: View {
    let onInvitation: (RoomInvitation) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var scanner = QRScannerModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    CameraPreview(session: scanner.capture.session)
                        .accessibilityHidden(true)
                    if !scanner.isRunning {
                        Color.black.opacity(0.8)
                        VStack(spacing: 12) {
                            if scanner.isStarting { ProgressView().tint(.white) }
                            else { Image(systemName: "camera").font(.largeTitle).accessibilityHidden(true) }
                            Text(scanner.message).multilineTextAlignment(.center)
                            if !scanner.isStarting {
                                Button("Try again") { Task { await scanner.start() } }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                        .foregroundStyle(.white).padding(24)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(scanner.isRunning ? scanner.message : "You can also open the host's invitation link or enter its room code.")
                    .font(.callout).multilineTextAlignment(.center)
                Text("Point the camera at the QR code on the TV or host device. Camera images stay on this device.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(16)
            .navigationTitle("Scan room QR code")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await scanner.start() }
            .onChange(of: scanner.invitation) { _, invitation in
                guard let invitation else { return }
                onInvitation(invitation)
                dismiss()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await scanner.start() } }
                else { scanner.stop() }
            }
            .onDisappear { scanner.stop() }
        }
        .tint(Palette.accent)
        #if os(macOS)
        .frame(width: 560, height: 520)
        #endif
    }
}

@MainActor @Observable
private final class QRScannerModel {
    var isRunning = false
    var isStarting = false
    var message = "Starting camera…"
    var invitation: RoomInvitation?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored lazy var capture = QRScannerCapture { [weak self] event, token in
        Task { @MainActor [weak self] in self?.receive(event, token: token) }
    }

    func start() async {
        guard !isStarting, !isRunning, invitation == nil else { return }
        let token = UUID(); generation = token
        isStarting = true; message = "Starting camera…"
        let permitted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permitted = true
        case .notDetermined: permitted = await AVCaptureDevice.requestAccess(for: .video)
        default: permitted = false
        }
        guard generation == token, !Task.isCancelled else { return }
        guard permitted else {
            isStarting = false
            message = "Allow Camera access for Family Translator in Settings to scan a room."
            return
        }
        capture.start(token: token)
    }

    func stop() {
        generation = UUID(); isStarting = false; isRunning = false
        capture.stop()
    }

    private func receive(_ event: QRScannerCapture.Event, token: UUID) {
        guard generation == token, invitation == nil else { return }
        switch event {
        case .started:
            isStarting = false; isRunning = true
            message = "Scanning for a Family Translator invitation…"
        case .failed(let explanation):
            isStarting = false; isRunning = false; message = explanation
        case .payload(let value):
            guard let result = RoomInvitation(qrPayload: value) else {
                message = "That isn't a Family Translator room QR code. Point at the host's invitation."
                return
            }
            stop()
            invitation = result
        }
    }
}

/// Capture configuration, start/stop and metadata callbacks are confined to
/// this serial queue. Only Sendable strings and status events cross to the UI.
private final class QRScannerCapture: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    enum Event: Sendable { case started, payload(String), failed(String) }
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "uk.co.familytranslator.qr-camera")
    private let onEvent: @Sendable (Event, UUID) -> Void
    private var token: UUID?
    private var configured = false
    private var lastPayload: String?
    private var observer: NSObjectProtocol?

    init(onEvent: @escaping @Sendable (Event, UUID) -> Void) { self.onEvent = onEvent }

    func start(token: UUID) {
        queue.async { [self] in
            self.token = token; lastPayload = nil
            do {
                if !configured { try configure() }
                for output in session.outputs.compactMap({ $0 as? AVCaptureMetadataOutput }) {
                    output.setMetadataObjectsDelegate(self, queue: queue)
                }
                if observer == nil {
                    observer = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] _ in
                        guard let self else { return }
                        self.queue.async { [self] in
                            guard let token = self.token else { return }
                            session.stopRunning()
                            onEvent(.failed("The camera stopped. Close other camera apps, then try again."), token)
                        }
                    }
                }
                session.startRunning()
                onEvent(session.isRunning ? .started : .failed("The camera could not start. Close other camera apps, then try again."), token)
            } catch { onEvent(.failed(error.localizedDescription), token) }
        }
    }

    func stop() {
        queue.async { [self] in
            token = nil
            for output in session.outputs.compactMap({ $0 as? AVCaptureMetadataOutput }) {
                output.setMetadataObjectsDelegate(nil, queue: nil)
            }
            session.stopRunning()
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        }
    }

    private func configure() throws {
        #if os(iOS)
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
        #else
        let device = AVCaptureDevice.default(for: .video)
        #endif
        guard let device else { throw ScannerError.unavailable }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        } catch { /* Fixed-focus cameras can still scan. */ }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for input in session.inputs { session.removeInput(input) }
        for output in session.outputs { session.removeOutput(output) }
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddInput(input) else { throw ScannerError.unavailable }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw ScannerError.unavailable }
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { throw ScannerError.unavailable }
        output.metadataObjectTypes = [.qr]
        configured = true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let token else { return }
        for object in metadataObjects {
            guard let value = (object as? AVMetadataMachineReadableCodeObject)?.stringValue, value != lastPayload else { continue }
            lastPayload = value
            onEvent(.payload(value), token)
        }
    }

    private enum ScannerError: LocalizedError {
        case unavailable
        var errorDescription: String? { "No QR-capable camera is available. Use an invitation link or enter the room code instead." }
    }
}

#if os(iOS)
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView { let view = PreviewView(); view.preview.session = session; return view }
    func updateUIView(_ view: PreviewView, context: Context) { view.setNeedsLayout() }
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            preview.videoGravity = .resizeAspectFill
            let angle: CGFloat
            switch window?.windowScene?.interfaceOrientation {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }
}
#else
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> PreviewView { let view = PreviewView(); view.preview.session = session; return view }
    func updateNSView(_ view: PreviewView, context: Context) { view.needsLayout = true }
    final class PreviewView: NSView {
        let preview = AVCaptureVideoPreviewLayer()
        override init(frame frameRect: NSRect) { super.init(frame: frameRect); wantsLayer = true; preview.videoGravity = .resizeAspectFill; layer?.addSublayer(preview) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func layout() { super.layout(); preview.frame = bounds }
    }
}
#endif
