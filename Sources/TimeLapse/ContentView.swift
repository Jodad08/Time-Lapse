import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: TimeLapseModel
    @EnvironmentObject private var camera: CameraManager

    var body: some View {
        HStack(spacing: 0) {
            previewPane
            Divider()
            sidebar
                .frame(width: 320)
        }
        .frame(minWidth: 860, minHeight: 540)
        .onAppear { camera.start() }
    }

    // MARK: Preview

    private var previewPane: some View {
        ZStack(alignment: .topLeading) {
            CameraPreview(session: camera.session)

            if let message = camera.errorMessage {
                Text(message)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !camera.isRunning {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if model.isRecording {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text("REC  \(model.frameCount) frames")
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.6), in: Capsule())
                .padding(12)
            }
        }
        .background(Color.black)
        .frame(minWidth: 480)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Form {
                Section("Camera") {
                    Picker("Camera", selection: Binding(
                        get: { camera.selectedDeviceID },
                        set: { camera.selectDevice(id: $0) })) {
                        ForEach(camera.devices, id: \.uniqueID) { device in
                            Text(device.localizedName).tag(device.uniqueID)
                        }
                    }
                    .disabled(model.isRecording || camera.devices.isEmpty)
                    if !camera.resolution.isEmpty {
                        LabeledContent("Resolution", value: camera.resolution)
                    }
                }

                Section("Capture") {
                    LabeledContent("Every") {
                        HStack(spacing: 4) {
                            TextField("", value: $model.interval, format: .number)
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                            Stepper("", value: $model.interval, in: 0.5...3600, step: 1)
                                .labelsHidden()
                            Text("sec")
                        }
                    }
                    Picker("Stop", selection: $model.stopMode) {
                        ForEach(StopMode.allCases) { Text($0.label).tag($0) }
                    }
                    if model.stopMode == .duration {
                        LabeledContent("After") {
                            HStack(spacing: 4) {
                                TextField("", value: $model.stopMinutes, format: .number)
                                    .frame(width: 60)
                                    .multilineTextAlignment(.trailing)
                                Text("min")
                            }
                        }
                    } else if model.stopMode == .frames {
                        LabeledContent("After") {
                            HStack(spacing: 4) {
                                TextField("", value: $model.stopFrames, format: .number)
                                    .frame(width: 60)
                                    .multilineTextAlignment(.trailing)
                                Text("frames")
                            }
                        }
                    }
                }
                .disabled(model.isRecording)

                Section("Video") {
                    Picker("Frame rate", selection: $model.fps) {
                        ForEach([12, 24, 25, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Text(estimate)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if model.isRecording, let start = model.startDate {
                    Section("Progress") {
                        TimelineView(.periodic(from: start, by: 1)) { context in
                            LabeledContent("Elapsed", value: formatDuration(context.date.timeIntervalSince(start)))
                        }
                        LabeledContent("Frames", value: "\(model.frameCount)")
                        LabeledContent("Video so far",
                                       value: formatDuration(Double(model.frameCount) / Double(model.fps), fractional: true))
                    }
                }
            }
            .formStyle(.grouped)

            controls
                .padding()
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Button {
                model.isRecording ? model.stop() : model.start()
            } label: {
                Label(model.isRecording ? "Stop" : "Start Time-Lapse",
                      systemImage: model.isRecording ? "stop.fill" : "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(model.isRecording ? .red : .accentColor)
            .disabled(!camera.isRunning && !model.isRecording)
            .keyboardShortcut(.return, modifiers: [.command])

            HStack {
                Button("Export MP4…") { model.exportCurrent() }
                    .disabled(model.isRecording || model.isExporting || model.sessionFolder == nil || model.frameCount == 0)
                Button("Show Frames") { model.revealFrames() }
            }
            .frame(maxWidth: .infinity)

            Button("Export Any Frames Folder…") { model.chooseFolderAndExport() }
                .buttonStyle(.link)
                .disabled(model.isExporting)

            if model.isExporting {
                ProgressView(value: model.exportProgress)
            }
            if !model.status.isEmpty {
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Helpers

    private var estimate: String {
        let interval = model.effectiveInterval
        let fps = Double(model.fps)
        switch model.stopMode {
        case .manual:
            let perHour = 3600 / interval / fps
            return "Each hour of capture makes \(formatDuration(perHour, fractional: true)) of video."
        case .duration:
            let frames = (model.stopMinutes * 60 / interval).rounded(.down) + 1
            return "≈ \(Int(frames)) frames → \(formatDuration(frames / fps, fractional: true)) of video."
        case .frames:
            let frames = Double(max(1, model.stopFrames))
            return "Takes \(formatDuration((frames - 1) * interval)) → \(formatDuration(frames / fps, fractional: true)) of video."
        }
    }
}

func formatDuration(_ seconds: Double, fractional: Bool = false) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "–" }
    if fractional && seconds < 60 {
        return String(format: "%.1f s", seconds)
    }
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
