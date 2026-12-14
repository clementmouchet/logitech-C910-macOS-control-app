import AppKit
@preconcurrency import AVFoundation
import Combine
import SwiftUI

@MainActor
final class CameraPreview: ObservableObject {
    enum Quality: String, CaseIterable {
        case hd = "720p"
        case fullHD = "1080p"

        var preset: AVCaptureSession.Preset {
            switch self {
            case .hd: .hd1280x720
            case .fullHD: .hd1920x1080
            }
        }
    }

    enum Status: Equatable {
        case stopped
        case starting
        case running
        case updatingZoom
        case permissionDenied
        case unavailable
        case failed(String)

        var isActive: Bool {
            self == .starting || self == .running || self == .updatingZoom
        }
    }

    @Published private(set) var quality = Quality.hd
    @Published private(set) var status = Status.stopped
    let session = AVCaptureSession()

    private let captureQueue = DispatchQueue(label: "io.github.clementmouchet.logitech-c910-control.preview")
    private var startTask: Task<Void, Never>?
    private var deviceID: String?

    func start(locationID: UInt32?) {
        guard !status.isActive else { return }
        guard let device = device(at: locationID) else {
            status = .unavailable
            return
        }

        status = .starting
        let id = device.uniqueID
        deviceID = id
        let selectedQuality = quality
        startTask = Task {
            let authorized: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                authorized = true
            case .notDetermined:
                authorized = await AVCaptureDevice.requestAccess(for: .video)
            default:
                authorized = false
            }
            guard !Task.isCancelled else { return }
            guard authorized else {
                stop(with: .permissionDenied)
                return
            }

            let result = await startCapture(deviceID: id, quality: selectedQuality)
            guard !Task.isCancelled else { return }
            if result == .running {
                status = .running
                startTask = nil
            } else {
                stop(with: result)
            }
        }
    }

    func stop() {
        stop(with: .stopped)
    }

    func selectQuality(_ newQuality: Quality, locationID: UInt32?) {
        guard newQuality != quality, status != .starting, status != .updatingZoom else { return }
        quality = newQuality
        if status == .running {
            stop()
            start(locationID: locationID)
        }
    }

    func cameraIsInUseByAnotherApp(locationID: UInt32?) -> Bool {
        device(at: locationID)?.isInUseByAnotherApplication == true
    }

    func withCapturePaused<Result>(_ apply: () async -> Result) async -> Result {
        guard status == .running, let deviceID else { return await apply() }
        status = .updatingZoom
        await withCheckedContinuation { continuation in
            captureQueue.async { [session] in
                Self.releaseCaptureInput(session)
                continuation.resume()
            }
        }
        let result = await apply()
        guard status == .updatingZoom else { return result }
        let resumed = await startCapture(deviceID: deviceID, quality: quality)
        guard status == .updatingZoom else { return result }
        if resumed == .running {
            status = .running
        } else {
            stop(with: resumed)
        }
        return result
    }

    func deviceDisconnected(_ notification: Notification) {
        guard let device = notification.object as? AVCaptureDevice, device.uniqueID == deviceID else { return }
        stop(with: .unavailable)
    }

    func runtimeError() {
        guard status == .starting || status == .running else { return }
        stop(with: .failed("The camera stopped. Try starting the preview again."))
    }

    private func stop(with newStatus: Status) {
        startTask?.cancel()
        startTask = nil
        deviceID = nil
        status = newStatus
        captureQueue.async { [session] in
            Self.releaseCaptureInput(session)
        }
    }

    private func device(at locationID: UInt32?) -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external], mediaType: .video, position: .unspecified
        ).devices.filter { $0.modelID == "UVC Camera VendorID_1133 ProductID_2081" }
        if let locationID {
            let matchingID = String(format: "0x%08x046d0821", locationID)
            if let match = devices.first(where: { $0.uniqueID.lowercased() == matchingID }) {
                return match
            }
        }
        return devices.count == 1 ? devices.first : nil
    }

    private func startCapture(deviceID: String, quality: Quality) async -> Status {
        await withCheckedContinuation { continuation in
            captureQueue.async { [session] in
                continuation.resume(returning: Self.startSession(session, deviceID: deviceID, quality: quality))
            }
        }
    }

    nonisolated private static func releaseCaptureInput(_ session: AVCaptureSession) {
        if session.isRunning {
            session.stopRunning()
        }
        session.beginConfiguration()
        for input in session.inputs {
            session.removeInput(input)
        }
        session.commitConfiguration()
    }

    nonisolated private static func startSession(
        _ session: AVCaptureSession, deviceID: String, quality: Quality
    ) -> Status {
        guard let device = AVCaptureDevice(uniqueID: deviceID), device.isConnected else { return .unavailable }
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            return .failed("Couldn’t open the C910 for preview.")
        }
        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return .failed("Couldn’t connect the C910 to the preview.")
        }
        session.addInput(input)
        guard session.canSetSessionPreset(quality.preset) else {
            session.removeInput(input)
            session.commitConfiguration()
            return .failed("The C910 couldn’t start a \(quality.rawValue) preview.")
        }
        session.sessionPreset = quality.preset
        session.commitConfiguration()
        session.startRunning()
        return session.isRunning ? .running : .failed("Couldn’t start the C910 preview.")
    }
}

struct CameraPreviewSurface: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView {
        PreviewView(session: session)
    }

    func updateNSView(_ view: PreviewView, context: Context) {}

    final class PreviewView: NSView {
        private let previewLayer: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            previewLayer = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            previewLayer.videoGravity = .resizeAspect
            previewLayer.backgroundColor = NSColor.black.cgColor
            wantsLayer = true
        }

        required init?(coder: NSCoder) {
            return nil
        }

        override func makeBackingLayer() -> CALayer {
            previewLayer
        }
    }
}
