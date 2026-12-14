import AVFoundation
import SwiftUI

@main
@MainActor
struct C910ControlApp: App {
    @StateObject private var camera = CameraModel()
    @StateObject private var preview = CameraPreview()

    var body: some Scene {
        Window("Logitech C910", id: "camera") {
            CameraSettingsView(camera: camera, preview: preview)
        }
        .defaultSize(width: 960, height: 560)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
private struct CameraSettingsView: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var preview: CameraPreview

    var body: some View {
        HSplitView {
            previewPane
                .frame(minWidth: 320, idealWidth: 510, maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 0) {
                statusBar
                Divider()
                if case .connected = camera.connection {
                    settings
                } else {
                    emptyState
                }
                if let message = camera.errorMessage {
                    Divider()
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
            .frame(minWidth: 350, idealWidth: 410, maxWidth: 520, maxHeight: .infinity)
        }
        .frame(minHeight: 390)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    camera.refresh()
                } label: {
                    Label("Refresh Camera Settings", systemImage: "arrow.clockwise")
                }
                .disabled(camera.isBusy)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .task {
            if case .checking = camera.connection {
                camera.refresh()
            }
        }
        .onDisappear { preview.stop() }
        .onChange(of: preview.status) { _, status in
            if status == .running || status == .unavailable {
                camera.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)
            .receive(on: RunLoop.main)) { notification in
                preview.deviceDisconnected(notification)
            }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification, object: preview.session)
            .receive(on: RunLoop.main)) { _ in
                preview.runtimeError()
            }
    }

    private var previewPane: some View {
        VStack(spacing: 12) {
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                CameraPreviewSurface(session: preview.session)
                    .opacity(preview.status == .running ? 1 : 0)
                    .accessibilityHidden(preview.status != .running)
                    .accessibilityLabel("Live Logitech C910 preview")
                switch preview.status {
                case .stopped:
                    ContentUnavailableView("Preview Off", systemImage: "video.slash")
                case .starting:
                    ProgressView("Starting Preview")
                case .running:
                    EmptyView()
                case .updatingZoom:
                    ProgressView("Applying Zoom")
                case .permissionDenied:
                    ContentUnavailableView(
                        "Camera Access Required",
                        systemImage: "video.slash",
                        description: Text("Allow camera access in System Settings under Privacy & Security.")
                    )
                case .unavailable:
                    ContentUnavailableView("Connect a Logitech C910", systemImage: "video.slash")
                case let .failed(message):
                    ContentUnavailableView("Preview Unavailable", systemImage: "video.slash", description: Text(message))
                }
            }
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 12))

            previewControls
        }
        .padding(20)
    }

    @ViewBuilder
    private var previewControls: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 6) {
                HStack {
                    previewButton.buttonStyle(.glass)
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(CameraPreview.Quality.allCases, id: \.self) { quality in
                            resolutionButton(quality)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Preview Resolution")
                }
            }
            .disabled(preview.status == .updatingZoom || camera.isBusy)
        } else {
            standardPreviewControls
        }
        #else
        standardPreviewControls
        #endif
    }

    private var previewButton: some View {
        Button {
            if preview.status.isActive {
                preview.stop()
            } else {
                preview.start(locationID: camera.locationID)
            }
        } label: {
            Label(
                preview.status.isActive ? "Stop Preview" : "Start Preview",
                systemImage: preview.status.isActive ? "stop.circle" : "video"
            )
        }
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    @ViewBuilder
    private func resolutionButton(_ quality: CameraPreview.Quality) -> some View {
        let selected = preview.quality == quality
        let button = Button(quality.rawValue) {
            preview.selectQuality(quality, locationID: camera.locationID)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(preview.status == .starting)
        if selected {
            button.buttonStyle(.glassProminent)
                .tint(.accentColor)
        } else {
            button.buttonStyle(.glass)
        }
    }
    #endif

    private var standardPreviewControls: some View {
        HStack {
            previewButton.buttonStyle(.bordered)
            Spacer()
            Picker("Preview Resolution", selection: Binding(
                get: { preview.quality },
                set: { preview.selectQuality($0, locationID: camera.locationID) }
            )) {
                ForEach(CameraPreview.Quality.allCases, id: \.self) { quality in
                    Text(quality.rawValue).tag(quality)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(preview.status == .starting)
        }
        .disabled(preview.status == .updatingZoom || camera.isBusy)
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Label(camera.connection.description, systemImage: camera.connection.icon)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if camera.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Communicating with camera")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            switch camera.connection {
            case .checking:
                Text("Looking for the Logitech C910…")
            case .disconnected:
                Text("Connect a Logitech C910 by USB, then click Refresh.")
            case .failed:
                Text("Click Refresh to try connecting to the camera again.")
            case .connected:
                EmptyView()
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private var settings: some View {
        VStack(spacing: 0) {
            Picker("Settings category", selection: $camera.category) {
                ForEach(CameraModel.Category.allCases, id: \.self) { category in
                    Text(category.rawValue).tag(category)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Form {
                switch camera.category {
                case .exposure:
                    exposureSettings
                case .image:
                    imageSettings
                case .framing:
                    framingSettings
                }
            }
            .formStyle(.grouped)
            .disabled(camera.isBusy)
        }
    }

    private var exposureSettings: some View {
        Group {
            settingsGroup("Exposure", controls: [.exposureMode, .exposureTime, .exposurePriority, .gain]) {
                menu(.exposureMode, options: exposureOptions)
                numeric(.exposureTime)
                numeric(.gain)
                toggle(.exposurePriority)
            }

            settingsGroup("Lighting", controls: [.rightLight, .backlightCompensation, .powerLineFrequency]) {
                toggle(.rightLight)
                toggle(.backlightCompensation)
                menu(.powerLineFrequency, options: flickerOptions)
            }
        }
    }

    private var imageSettings: some View {
        Group {
            settingsGroup("White Balance", controls: [.autoWhiteBalance, .whiteBalanceTemperature]) {
                toggle(.autoWhiteBalance)
                numeric(.whiteBalanceTemperature)
            }

            settingsGroup("Picture", controls: [.brightness, .contrast, .saturation, .sharpness]) {
                numeric(.brightness)
                numeric(.contrast)
                numeric(.saturation)
                numeric(.sharpness)
            }
        }
    }

    private var framingSettings: some View {
        Group {
            settingsGroup("Focus", controls: [.autoFocus, .focus]) {
                toggle(.autoFocus)
                numeric(.focus)
            }

            settingsGroup("Framing", controls: [.zoom, .panTilt]) {
                zoomStepper
                if camera.reading(.zoom) != nil, preview.status == .running, preview.quality == .fullHD {
                    Text("The C910 can limit zoom at 1080p. Use a 720p preview to check framing.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let reading = camera.reading(.panTilt),
                   let value = camera.displayedValue(for: .panTilt) {
                    numericRow("Pan", control: .panTilt, reading: reading, value: value, showsApply: false)
                    numericRow("Tilt", control: .panTilt, reading: reading, value: value, secondary: true, showsApply: false)
                    if camera.hasDraft(for: .panTilt) {
                        Button("Apply Pan and Tilt") {
                            camera.applyDraft(for: .panTilt)
                        }
                        .disabled(!camera.canWrite(.panTilt))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var zoomStepper: some View {
        if let reading = camera.reading(.zoom),
           let minimum = reading.minimum?.primary, let maximum = reading.maximum?.primary,
           minimum < maximum {
            Stepper(
                value: Binding(
                    get: { camera.reading(.zoom)?.current.primary ?? reading.current.primary },
                    set: { camera.writeZoom($0, preview: preview) }
                ),
                in: minimum...maximum,
                step: max(1, Int(reading.step?.primary ?? 1))
            ) {
                LabeledContent("Zoom Level", value: reading.current.primary.formatted())
            }
            .disabled(!camera.canWrite(.zoom) || preview.status == .starting)
        } else if let reading = camera.reading(.zoom) {
            LabeledContent("Zoom Level", value: reading.current.primary.formatted())
        }
    }

    private struct Choice: Identifiable {
        let id: Int32
        let label: String

        init(_ id: Int32, _ label: String) {
            self.id = id
            self.label = label
        }
    }

    private var exposureOptions: [Choice] {
        guard let mask = camera.reading(.exposureMode)?.step?.primary else { return [] }
        return [
            Choice(1, "Manual"),
            Choice(2, "Automatic"),
            Choice(4, "Shutter priority"),
            Choice(8, "Aperture priority"),
        ].filter { mask & $0.id != 0 }
    }

    private var flickerOptions: [Choice] {
        guard let reading = camera.reading(.powerLineFrequency) else { return [] }
        return [
            Choice(0, "Off"),
            Choice(1, "50 Hz"),
            Choice(2, "60 Hz"),
            Choice(3, "Automatic"),
        ].filter { choice in
            guard let min = reading.minimum?.primary, let max = reading.maximum?.primary else {
                return choice.id == reading.current.primary
            }
            return choice.id >= min && choice.id <= max
        }
    }

    @ViewBuilder
    private func settingsGroup<Content: View>(
        _ title: String,
        controls: [CameraControl],
        @ViewBuilder content: () -> Content
    ) -> some View {
        if controls.contains(where: { camera.reading($0) != nil }) {
            Section(title) {
                content()
            }
        }
    }

    private func settingRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8, content: content)
        }
    }

    @ViewBuilder
    private func toggle(_ control: CameraControl) -> some View {
        if let reading = camera.reading(control) {
            Toggle(control.title, isOn: Binding(
                get: { camera.reading(control)?.current.primary == 1 },
                set: { camera.write(ControlValue($0 ? 1 : 0), for: control) }
            ))
            .toggleStyle(.switch)
            .disabled(!camera.canWrite(control) || !(0...1).contains(reading.current.primary))
        }
    }

    @ViewBuilder
    private func menu(_ control: CameraControl, options: [Choice]) -> some View {
        if let reading = camera.reading(control) {
            let hasCurrent = options.contains { $0.id == reading.current.primary }
            let choices = hasCurrent ? options : options + [Choice(reading.current.primary, "Current (\(reading.current.primary))")]
            Picker(control.title, selection: Binding(
                get: { camera.reading(control)?.current.primary ?? reading.current.primary },
                set: { camera.write(ControlValue($0), for: control) }
            )) {
                ForEach(choices) { choice in
                    Text(choice.label)
                        .tag(choice.id)
                        .disabled(!hasCurrent && choice.id == reading.current.primary)
                }
            }
            .pickerStyle(.menu)
            .disabled(!camera.canWrite(control) || choices.count < 2)
        }
    }

    @ViewBuilder
    private func numeric(_ control: CameraControl) -> some View {
        if let reading = camera.reading(control), let value = camera.displayedValue(for: control) {
            numericRow(control.title, control: control, reading: reading, value: value)
        }
    }

    private func numericRow(
        _ title: String,
        control: CameraControl,
        reading: ControlReading,
        value: ControlValue,
        secondary: Bool = false,
        showsApply: Bool = true
    ) -> some View {
        let keyPath: WritableKeyPath<ControlValue, Int32> = secondary ? \.secondary : \.primary
        let enabled = camera.canWrite(control)
        let draft = camera.hasDraft(for: control)
        return settingRow(title) {
            if let min = reading.minimum?[keyPath: keyPath],
               let max = reading.maximum?[keyPath: keyPath],
               min < max {
                let step = maxStep(reading.step?[keyPath: keyPath], min: min, max: max)
                Slider(
                    value: Binding(
                        get: {
                            Double(camera.displayedValue(for: control)?[keyPath: keyPath] ?? min)
                        },
                        set: { changed in
                            guard var selection = camera.displayedValue(for: control) else { return }
                            selection[keyPath: keyPath] = Int32(changed.rounded())
                            camera.stage(selection, for: control)
                        }
                    ),
                    in: Double(min)...Double(max),
                    step: step,
                    label: { Text(title) }
                )
                .labelsHidden()
                .frame(minWidth: 80)
                .disabled(!enabled)
            } else {
                Spacer()
            }
            Text(control.displayValue(value[keyPath: keyPath]))
                .font(.body.monospacedDigit())
                .accessibilityLabel("\(title), \(control.displayValue(value[keyPath: keyPath]))")
            if showsApply && draft {
                Button("Apply") {
                    camera.applyDraft(for: control)
                }
                .disabled(!enabled)
                .accessibilityLabel("Apply \(control.title.lowercased())")
            }
        }
    }

    private func maxStep(_ step: Int32?, min: Int32, max: Int32) -> Double {
        Swift.min(Double(max) - Double(min), Double(Swift.max(1, step ?? 1)))
    }
}
