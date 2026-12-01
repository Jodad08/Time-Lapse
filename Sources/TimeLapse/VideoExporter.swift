import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

enum ExportError: LocalizedError {
    case noFrames
    case unreadableImage(URL)
    case writer(String)

    var errorDescription: String? {
        switch self {
        case .noFrames: return "No image files were found."
        case .unreadableImage(let url): return "Could not read \(url.lastPathComponent)."
        case .writer(let message): return message
        }
    }
}

/// Stitches a folder of still images into an H.264 MP4.
enum VideoExporter {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff"]

    /// Image files in `folder`, in natural filename order (frame_2 before frame_10).
    static func frameURLs(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Blocking. Call from a background queue. `progress` receives 0...1.
    static func export(frames: [URL], to output: URL, fps: Int, progress: (Double) -> Void) throws {
        guard let firstURL = frames.first else { throw ExportError.noFrames }
        guard let first = loadImage(firstURL) else { throw ExportError.unreadableImage(firstURL) }

        // Keep within what the hardware H.264 encoder handles, and use even dimensions.
        let srcW = Double(first.width), srcH = Double(first.height)
        let (maxW, maxH): (Double, Double) = srcW >= srcH ? (3840, 2160) : (2160, 3840)
        let scale = min(1.0, maxW / srcW, maxH / srcH)
        let width = Int(srcW * scale) & ~1
        let height = Int(srcH * scale) & ~1
        let fps = max(1, fps)

        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let bitrate = Int(Double(width * height * fps) * 0.2)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: fps,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ])

        guard writer.canAdd(input) else { throw ExportError.writer("Could not configure the video encoder.") }
        writer.add(input)
        guard writer.startWriting() else {
            throw ExportError.writer(writer.error?.localizedDescription ?? "Could not start writing the video.")
        }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let progressStep = max(1, frames.count / 200)
        var written: Int64 = 0

        for (index, url) in frames.enumerated() {
            try autoreleasepool {
                let image: CGImage?
                if index == 0 { image = first } else { image = loadImage(url) }
                guard let image else { return } // skip unreadable frames

                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed {
                        throw ExportError.writer(writer.error?.localizedDescription ?? "Encoding failed.")
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }

                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let pixelBuffer = buffer else {
                    throw ExportError.writer("Could not allocate a video frame.")
                }

                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer),
                                       width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                                       space: colorSpace, bitmapInfo: bitmapInfo) {
                    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                    ctx.interpolationQuality = .high
                    // Aspect-fit, in case frames in the folder differ in size.
                    let fit = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
                    let w = Double(image.width) * fit, h = Double(image.height) * fit
                    ctx.draw(image, in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2,
                                               width: w, height: h))
                }
                CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

                let time = CMTime(value: written, timescale: CMTimeScale(fps))
                guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
                    throw ExportError.writer(writer.error?.localizedDescription ?? "Could not encode a frame.")
                }
                written += 1
            }
            if index % progressStep == 0 {
                progress(Double(index + 1) / Double(frames.count))
            }
        }

        guard written > 0 else {
            writer.cancelWriting()
            throw ExportError.noFrames
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw ExportError.writer(writer.error?.localizedDescription ?? "Could not finish the video.")
        }
        progress(1)
    }
}
