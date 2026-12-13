import SwiftUI

@main
@MainActor
struct C910ControlApp: App {
    @StateObject private var camera = CameraModel()

    var body: some Scene {
        Window("Logitech C910", id: "camera") {
            CameraSettingsView(camera: camera)
        }
        .defaultSize(width: 660, height: 600)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
private struct CameraSettingsView: View {
    @ObservedObject var camera: CameraModel

    var body: some View {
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
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .frame(minWidth: 590, minHeight: 430)
        .task {
            if case .checking = camera.connection {
                camera.refresh()
            }
        }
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
            Button {
                camera.refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(camera.isBusy)
            .keyboardShortcut("r", modifiers: .command)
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

            ScrollView {
                VStack(spacing: 14) {
                    switch camera.category {
                    case .exposure:
                        exposureSettings
                    case .image:
                        imageSettings
                    case .framing:
                        framingSettings
                    }
                }
                .padding(20)
                .disabled(camera.isBusy)
            }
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
                numeric(.zoom)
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
            GroupBox(title) {
                VStack(alignment: .leading, spacing: 10, content: content)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func settingRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .frame(width: 194, alignment: .leading)
                .accessibilityHidden(true)
            content()
        }
        .frame(minHeight: 24)
    }

    @ViewBuilder
    private func toggle(_ control: CameraControl) -> some View {
        if let reading = camera.reading(control) {
            settingRow(control.title) {
                Toggle(control.title, isOn: Binding(
                    get: { camera.reading(control)?.current.primary == 1 },
                    set: { camera.write(ControlValue($0 ? 1 : 0), for: control) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!camera.canWrite(control) || !(0...1).contains(reading.current.primary))
            }
        }
    }

    @ViewBuilder
    private func menu(_ control: CameraControl, options: [Choice]) -> some View {
        if let reading = camera.reading(control) {
            let hasCurrent = options.contains { $0.id == reading.current.primary }
            let choices = hasCurrent ? options : options + [Choice(reading.current.primary, "Current (\(reading.current.primary))")]
            settingRow(control.title) {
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
                .labelsHidden()
                .frame(maxWidth: 185)
                .disabled(!camera.canWrite(control) || choices.count < 2)
            }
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
                .disabled(!enabled)
            } else {
                Spacer()
            }
            Text(control.displayValue(value[keyPath: keyPath]))
                .font(.body.monospacedDigit())
                .frame(width: 78, alignment: .trailing)
                .accessibilityLabel("\(title), \(control.displayValue(value[keyPath: keyPath]))")
            Button("Apply") {
                camera.applyDraft(for: control)
            }
            .frame(width: 64, alignment: .trailing)
            .opacity(showsApply && draft ? 1 : 0)
            .disabled(!showsApply || !draft || !enabled)
            .accessibilityHidden(!showsApply || !draft)
            .accessibilityLabel("Apply \(control.title.lowercased())")
        }
    }

    private func maxStep(_ step: Int32?, min: Int32, max: Int32) -> Double {
        Swift.min(Double(max) - Double(min), Double(Swift.max(1, step ?? 1)))
    }
}
