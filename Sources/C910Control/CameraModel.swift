import C910USB
import Combine
import Foundation
import IOKit

enum CameraControl: Int32, CaseIterable, Sendable {
    case exposureMode
    case exposureTime
    case exposurePriority
    case gain
    case autoWhiteBalance
    case whiteBalanceTemperature
    case autoFocus
    case focus
    case brightness
    case contrast
    case saturation
    case sharpness
    case backlightCompensation
    case powerLineFrequency
    case zoom
    case panTilt
    case rightLight

    var title: String {
        switch self {
        case .exposureMode: "Exposure mode"
        case .exposureTime: "Exposure time"
        case .exposurePriority: "Allow frame-rate adjustment"
        case .gain: "Gain"
        case .autoWhiteBalance: "Auto white balance"
        case .whiteBalanceTemperature: "White balance"
        case .autoFocus: "Autofocus"
        case .focus: "Focus"
        case .brightness: "Brightness"
        case .contrast: "Contrast"
        case .saturation: "Saturation"
        case .sharpness: "Sharpness"
        case .backlightCompensation: "Backlight compensation"
        case .powerLineFrequency: "Anti-flicker"
        case .zoom: "Zoom"
        case .panTilt: "Pan and tilt"
        case .rightLight: "RightLight"
        }
    }

    func displayValue(_ value: Int32) -> String {
        switch self {
        case .exposureTime:
            return (Double(value) / 10).formatted(.number.precision(.fractionLength(1))) + " ms"
        case .whiteBalanceTemperature:
            return value.formatted() + " K"
        case .panTilt:
            return (Double(value) / 3600).formatted(.number.precision(.fractionLength(0...1))) + "°"
        default:
            return value.formatted()
        }
    }
}

struct ControlValue: Equatable, Sendable {
    var primary: Int32
    var secondary: Int32 = 0

    init(_ primary: Int32, _ secondary: Int32 = 0) {
        self.primary = primary
        self.secondary = secondary
    }

    init(_ value: C910Value) {
        self.init(value.primary, value.secondary)
    }
}

struct ControlReading: Sendable {
    let current: ControlValue
    let minimum: ControlValue?
    let maximum: ControlValue?
    let step: ControlValue?
    let supportsWriting: Bool
    let disabledByAutoMode: Bool

    init(_ reading: C910ControlInfo) {
        current = ControlValue(reading.current)
        minimum = reading.valid & UInt32(C910_VALID_MINIMUM) != 0 ? ControlValue(reading.minimum) : nil
        maximum = reading.valid & UInt32(C910_VALID_MAXIMUM) != 0 ? ControlValue(reading.maximum) : nil
        step = reading.valid & UInt32(C910_VALID_STEP) != 0 ? ControlValue(reading.step) : nil
        supportsWriting = reading.capabilities & UInt8(C910_CAPABILITY_SET) != 0
        disabledByAutoMode = reading.capabilities & UInt8(C910_CAPABILITY_AUTO_DISABLED) != 0
    }
}

private enum CameraReadings: Sendable {
    case connected([CameraControl: ControlReading], failures: Int, locationID: UInt32)
    case disconnected
    case failed(Int32)
}

private struct CameraTransaction: Sendable {
    let readings: CameraReadings
    var writeFailure: Int32?
}

private actor CameraUSB {
    func transact(write: (CameraControl, ControlValue)? = nil) -> CameraTransaction {
        var pointer: OpaquePointer?
        let result = c910_open(&pointer)
        guard result == 0, let device = pointer else {
            return CameraTransaction(readings: result == C910_RESULT_NOT_FOUND ? .disconnected : .failed(result))
        }
        defer { c910_close(device) }

        var writeFailure: Int32?
        if let (control, value) = write {
            let status = c910_write(
                device,
                control.rawValue,
                C910Value(primary: value.primary, secondary: value.secondary)
            )
            if status != 0 {
                writeFailure = status
            }
        }

        var readings: [CameraControl: ControlReading] = [:]
        var failures: [Int32] = []
        for control in CameraControl.allCases {
            var reading = C910ControlInfo()
            let status = c910_read(device, control.rawValue, &reading)
            if status == 0 && reading.valid & UInt32(C910_VALID_CURRENT) != 0 {
                readings[control] = ControlReading(reading)
            } else if status != C910_RESULT_UNSUPPORTED {
                failures.append(status)
            }
        }
        if readings.isEmpty, let failure = failures.first {
            return CameraTransaction(
                readings: failure == C910_RESULT_NOT_FOUND || failure == kIOReturnNoDevice
                    ? .disconnected : .failed(failure),
                writeFailure: writeFailure
            )
        }
        return CameraTransaction(
            readings: .connected(readings, failures: failures.count, locationID: c910_location_id(device)),
            writeFailure: writeFailure
        )
    }
}

@MainActor
final class CameraModel: ObservableObject {
    enum Category: String, CaseIterable {
        case exposure = "Exposure"
        case image = "Image"
        case framing = "Focus & Framing"
    }

    enum Connection {
        case checking
        case connected
        case disconnected
        case failed

        var description: String {
            switch self {
            case .checking: "Checking for a camera"
            case .connected: "Camera connected"
            case .disconnected: "Camera disconnected"
            case .failed: "Camera unavailable"
            }
        }

        var icon: String {
            switch self {
            case .checking: "camera"
            case .connected: "checkmark.circle"
            case .disconnected: "video.slash"
            case .failed: "exclamationmark.circle"
            }
        }
    }

    private struct Draft {
        let original: ControlValue
        let value: ControlValue
    }

    @Published var category = Category.exposure
    @Published private(set) var connection: Connection = .checking
    @Published private(set) var locationID: UInt32?
    @Published private(set) var readings: [CameraControl: ControlReading] = [:]
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?
    @Published private var drafts: [CameraControl: Draft] = [:]
    private let usb = CameraUSB()

    func refresh() {
        run()
    }

    func reading(_ control: CameraControl) -> ControlReading? {
        readings[control]
    }

    func canWrite(_ control: CameraControl) -> Bool {
        guard let reading = reading(control), reading.supportsWriting, !reading.disabledByAutoMode else {
            return false
        }
        return control != .focus || readings[.autoFocus]?.current.primary != 1
    }

    func displayedValue(for control: CameraControl) -> ControlValue? {
        drafts[control]?.value ?? readings[control]?.current
    }

    func hasDraft(for control: CameraControl) -> Bool {
        drafts[control] != nil
    }

    func stage(_ value: ControlValue, for control: CameraControl) {
        guard !isBusy, canWrite(control), let current = readings[control]?.current else { return }
        drafts[control] = value == current ? nil : Draft(original: current, value: value)
    }

    func applyDraft(for control: CameraControl) {
        guard let draft = drafts[control] else { return }
        write(draft.value, for: control)
    }

    func write(_ value: ControlValue, for control: CameraControl) {
        guard canWrite(control), value != readings[control]?.current else { return }
        run(write: (control, value))
    }

    func writeZoom(_ level: Int32, preview: CameraPreview) {
        let value = ControlValue(level)
        guard canWrite(.zoom), value != reading(.zoom)?.current else { return }
        run(write: (.zoom, value), zoomPreview: preview)
    }

    private func run(write: (CameraControl, ControlValue)? = nil, zoomPreview: CameraPreview? = nil) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            var result: CameraTransaction
            if let zoomPreview {
                let wasRunning = zoomPreview.status == .running
                let applied: CameraTransaction? = await zoomPreview.withCapturePaused {
                    guard !zoomPreview.cameraIsInUseByAnotherApp(locationID: locationID) else {
                        return nil
                    }
                    return await usb.transact(write: write)
                }
                guard let applied else {
                    errorMessage = "Another app is using the C910. Stop video in that app, then change zoom."
                    return
                }
                result = applied
                if wasRunning, zoomPreview.status == .running, applied.writeFailure == nil {
                    result = await usb.transact()
                }
            } else {
                result = await usb.transact(write: write)
            }
            update(with: result, write: write)
        }
    }

    private func update(with result: CameraTransaction, write: (CameraControl, ControlValue)?) {
        switch result.readings {
        case let .connected(newReadings, failures, locationID):
            connection = .connected
            self.locationID = locationID == 0 ? nil : locationID
            readings = newReadings
            drafts = drafts.filter { control, draft in
                if let (appliedControl, _) = write, control == appliedControl, result.writeFailure == nil {
                    return false
                }
                return canWrite(control) && newReadings[control]?.current == draft.original
            }
            if newReadings.isEmpty {
                errorMessage = "The camera reported no readable settings."
            } else if failures > 0 {
                errorMessage = "Some camera settings could not be read."
            }
        case .disconnected:
            connection = .disconnected
            locationID = nil
            readings = [:]
            drafts = [:]
        case let .failed(status):
            connection = .failed
            locationID = nil
            readings = [:]
            drafts = [:]
            errorMessage = "Couldn’t read camera settings (\(errorCode(status)))."
        }

        if let (control, requested) = write {
            if let status = result.writeFailure {
                errorMessage = writeError(for: control, status: status)
            } else if let returned = readings[control]?.current, returned != requested {
                errorMessage = "The camera reported a different value for \(control.title.lowercased())."
            }
        }
    }

    private func writeError(for control: CameraControl, status: Int32) -> String {
        switch Int(status) {
        case C910_RESULT_NOT_FOUND: "Connect the camera, then refresh and try again."
        case C910_RESULT_UNSUPPORTED: "\(control.title) is unavailable on this camera."
        case C910_RESULT_INVALID_VALUE: "The camera rejected the requested value for \(control.title.lowercased())."
        case C910_RESULT_DISABLED: "\(control.title) is locked by the current camera mode."
        default: "Couldn’t apply \(control.title.lowercased()) (\(errorCode(status)))."
        }
    }

    private func errorCode(_ status: Int32) -> String {
        String(format: "0x%08X", UInt32(bitPattern: status))
    }
}
