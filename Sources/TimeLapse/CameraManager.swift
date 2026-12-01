import AVFoundation
import CoreImage
import Foundation

enum CaptureError: LocalizedError {
    case noImage
    case skipped

    var errorDescription: String? {
        switch self {
        case .noImage: return "The camera did not return an image."
        case .skipped: return "Frame skipped because the camera fell behind."
        }
    }
}

/// Owns the AVCaptureSession. Frames are only encoded when a capture is requested,
/// so the camera can run continuously (keeping exposure/white balance settled)
/// without writing anything to disk between time-lapse shots.
final class CameraManager: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    @Published private(set) var devices: [AVCaptureDevice] = []
    @Published private(set) var selectedDeviceID: String = ""
    @Published private(set) var authorized = false
    @Published private(set) var isRunning = false
    @Published private(set) var resolution: String = ""
    @Published private(set) var errorMessage: String?

    private let sessionQueue = DispatchQueue(label: "timelapse.camera.session")
    private let videoQueue = DispatchQueue(label: "timelapse.camera.frames")
    private let videoOutput = AVCaptureVideoDataOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var outputAdded = false
    private let ciContext = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private struct Request {
        let url: URL
        let completion: (Result<Void, Error>) -> Void
    }
    private let requestLock = NSLock()
    private var pending: [Request] = []
    private var observers: [NSObjectProtocol] = []
    private var started = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshDevices()
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Asks for camera permission (if needed) and starts the preview.
    func start() {
        guard !started else { return }
        started = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
            refreshDevices()
            selectDevice(id: selectedDeviceID)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    self.authorized = granted
                    if granted {
                        self.refreshDevices()
                        self.selectDevice(id: self.selectedDeviceID)
                    } else {
                        self.errorMessage = "Camera access was denied. Enable it in System Settings → Privacy & Security → Camera, then relaunch."
                    }
                }
            }
        default:
            errorMessage = "Camera access is off. Enable it in System Settings → Privacy & Security → Camera, then relaunch."
        }
    }

    func refreshDevices() {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types += [.external, .continuityCamera]
        } else {
            types.append(.externalUnknown)
        }
        let found = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: .video, position: .unspecified
        ).devices
        devices = found
        if !found.contains(where: { $0.uniqueID == selectedDeviceID }) {
            let fallback = AVCaptureDevice.default(for: .video)?.uniqueID ?? found.first?.uniqueID ?? ""
            if !selectedDeviceID.isEmpty && authorized {
                selectDevice(id: fallback)
            } else {
                selectedDeviceID = fallback
            }
        }
    }

    func selectDevice(id: String) {
        selectedDeviceID = id
        guard authorized else { return }
        sessionQueue.async { self.configureSession(deviceID: id) }
    }

    private func configureSession(deviceID: String) {
        guard let device = AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video) else {
            DispatchQueue.main.async {
                self.isRunning = false
                self.errorMessage = "No camera found."
            }
            return
        }

        session.beginConfiguration()
        if let current = currentInput {
            session.removeInput(current)
            currentInput = nil
        }
        var failure: String?
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
            } else {
                failure = "Could not use \(device.localizedName)."
            }
        } catch {
            failure = "Could not open \(device.localizedName): \(error.localizedDescription)"
        }

        if !outputAdded {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
                outputAdded = true
            }
        }

        // Use the highest resolution the camera offers.
        let presets: [AVCaptureSession.Preset] = [.hd4K3840x2160, .hd1920x1080, .hd1280x720, .high]
        for preset in presets where session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
            break
        }
        session.commitConfiguration()

        if !session.isRunning && failure == nil {
            session.startRunning()
        }

        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let running = session.isRunning && failure == nil
        DispatchQueue.main.async {
            self.isRunning = running
            self.errorMessage = failure
            self.resolution = running ? "\(dims.width) × \(dims.height)" : ""
        }
    }

    /// Saves the next camera frame as a JPEG. The completion runs on the main queue.
    func captureFrame(to url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        var dropped: [Request] = []
        requestLock.lock()
        pending.append(Request(url: url, completion: completion))
        if pending.count > 3 {
            dropped = Array(pending.prefix(pending.count - 3))
            pending.removeFirst(dropped.count)
        }
        requestLock.unlock()
        for request in dropped {
            DispatchQueue.main.async { request.completion(.failure(CaptureError.skipped)) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        requestLock.lock()
        guard !pending.isEmpty else {
            requestLock.unlock()
            return
        }
        let request = pending.removeFirst()
        requestLock.unlock()

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            DispatchQueue.main.async { request.completion(.failure(CaptureError.noImage)) }
            return
        }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        do {
            try ciContext.writeJPEGRepresentation(of: image, to: request.url, colorSpace: colorSpace,
                                                  options: [quality: 0.92])
            DispatchQueue.main.async { request.completion(.success(())) }
        } catch {
            DispatchQueue.main.async { request.completion(.failure(error)) }
        }
    }
}
