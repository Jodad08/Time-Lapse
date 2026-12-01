import AppKit
import Foundation
import UniformTypeIdentifiers

enum StopMode: String, CaseIterable, Identifiable {
    case manual, duration, frames
    var id: String { rawValue }
    var label: String {
        switch self {
        case .manual: return "When I press Stop"
        case .duration: return "After a duration"
        case .frames: return "After a number of frames"
        }
    }
}

/// Recording state, settings and export. All state is touched on the main thread.
final class TimeLapseModel: ObservableObject {
    let camera = CameraManager()

    // Settings (persisted)
    @Published var interval: Double { didSet { defaults.set(interval, forKey: Keys.interval) } }
    @Published var stopMode: StopMode { didSet { defaults.set(stopMode.rawValue, forKey: Keys.stopMode) } }
    @Published var stopMinutes: Double { didSet { defaults.set(stopMinutes, forKey: Keys.stopMinutes) } }
    @Published var stopFrames: Int { didSet { defaults.set(stopFrames, forKey: Keys.stopFrames) } }
    @Published var fps: Int { didSet { defaults.set(fps, forKey: Keys.fps) } }

    // Recording state
    @Published private(set) var isRecording = false
    @Published private(set) var frameCount = 0
    @Published private(set) var startDate: Date?
    @Published private(set) var sessionFolder: URL?

    // Export state
    @Published private(set) var isExporting = false
    @Published private(set) var exportProgress: Double = 0

    @Published var status: String = ""

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var nextIndex = 0

    private enum Keys {
        static let interval = "interval"
        static let stopMode = "stopMode"
        static let stopMinutes = "stopMinutes"
        static let stopFrames = "stopFrames"
        static let fps = "fps"
    }

    init() {
        let d = UserDefaults.standard
        interval = d.object(forKey: Keys.interval) as? Double ?? 5
        stopMode = StopMode(rawValue: d.string(forKey: Keys.stopMode) ?? "") ?? .manual
        stopMinutes = d.object(forKey: Keys.stopMinutes) as? Double ?? 60
        stopFrames = d.object(forKey: Keys.stopFrames) as? Int ?? 600
        fps = d.object(forKey: Keys.fps) as? Int ?? 30
    }

    static var baseFolder: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        return movies.appendingPathComponent("Time-Lapse", isDirectory: true)
    }

    var effectiveInterval: Double { max(0.5, interval) }

    // MARK: Recording

    func start() {
        guard !isRecording, camera.isRunning else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = Self.baseFolder.appendingPathComponent(formatter.string(from: Date()), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            status = "Could not create \(folder.path): \(error.localizedDescription)"
            return
        }

        sessionFolder = folder
        frameCount = 0
        nextIndex = 0
        startDate = Date()
        isRecording = true
        status = "Recording to \(folder.lastPathComponent)"

        // Keep the Mac awake and stop App Nap from throttling the timer.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Recording a time-lapse")

        captureFrame()
        let timer = Timer(timeInterval: effectiveInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = min(0.1, effectiveInterval * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        guard isRecording else { return }
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        isRecording = false
        status = "Captured \(frameCount) frame\(frameCount == 1 ? "" : "s"). Export to make the MP4."
    }

    private func tick() {
        if stopMode == .duration, let startDate,
           Date().timeIntervalSince(startDate) >= stopMinutes * 60 {
            stop()
            return
        }
        captureFrame()
    }

    private func captureFrame() {
        guard let folder = sessionFolder else { return }
        nextIndex += 1
        let url = folder.appendingPathComponent(String(format: "frame_%06d.jpg", nextIndex))
        camera.captureFrame(to: url) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                guard self.isRecording else { return }
                self.frameCount += 1
                if self.stopMode == .frames && self.frameCount >= max(1, self.stopFrames) {
                    self.stop()
                }
            case .failure(let error):
                self.status = "Frame \(self.nextIndex) failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Export

    func exportCurrent() {
        guard let folder = sessionFolder else { return }
        export(folder: folder)
    }

    func chooseFolderAndExport() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder of frames"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        try? FileManager.default.createDirectory(at: Self.baseFolder, withIntermediateDirectories: true)
        panel.directoryURL = Self.baseFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        export(folder: folder)
    }

    func revealFrames() {
        let target = sessionFolder ?? Self.baseFolder
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.open(target)
    }

    private func export(folder: URL) {
        guard !isExporting else { return }
        let frames = VideoExporter.frameURLs(in: folder)
        guard !frames.isEmpty else {
            status = "No images found in \(folder.lastPathComponent)."
            return
        }

        let panel = NSSavePanel()
        panel.title = "Export Time-Lapse"
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "Time-Lapse \(folder.lastPathComponent).mp4"
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let output = panel.url else { return }

        isExporting = true
        exportProgress = 0
        status = "Exporting \(frames.count) frames at \(fps) fps…"
        let fps = self.fps

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try VideoExporter.export(frames: frames, to: output, fps: fps) { value in
                    DispatchQueue.main.async { self.exportProgress = value }
                }
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.status = "Saved \(output.lastPathComponent)"
                    NSWorkspace.shared.activateFileViewerSelecting([output])
                }
            } catch {
                DispatchQueue.main.async {
                    self.isExporting = false
                    self.status = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
