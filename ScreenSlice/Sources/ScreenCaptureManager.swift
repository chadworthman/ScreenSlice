import Foundation
import ScreenCaptureKit
import CoreMedia

@MainActor
final class ScreenCaptureManager: NSObject {
    private(set) var isCapturing = false

    private var stream: SCStream?
    private var streamOutput: StreamOutput?
    private var display: SCDisplay?
    private var sourceRect: CGRect = .zero // display-relative, top-left origin, points
    private var outputSize: (width: Int, height: Int) = (1440, 1080)
    private var fps = 30

    private var updateInFlight = false
    private var updatePending = false

    private let videoQueue = DispatchQueue(label: "com.chadworthman.screenslice.video", qos: .userInteractive)

    var onFrameReceived: (@Sendable (IOSurface) -> Void)?
    /// Fires when the system stops the stream (permission revoked, display
    /// gone, user clicked Stop in the macOS screen-sharing menu).
    var onStopped: ((Error) -> Void)?

    // MARK: - Public API

    /// Starts capturing `rect` (screen-local points, bottom-left origin) of the
    /// given display, scaled to `outputSize` pixels.
    func startCapture(displayID: CGDirectDisplayID, rect: CGRect,
                      outputSize: (width: Int, height: Int), fps: Int = 30) async throws {
        guard !isCapturing else { return }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.noDisplayFound
        }
        self.display = display
        self.outputSize = outputSize
        self.fps = fps
        sourceRect = convert(rect, on: display)
        ssLog("Display \(display.displayID): \(display.width)x\(display.height); source \(sourceRect) → \(outputSize)")

        // Exclude our own windows (overlay, render window) from capture
        let ownApps = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let handler = onFrameReceived
        let output = StreamOutput { handler?($0) }
        let stream = SCStream(filter: filter, configuration: makeConfig(), delegate: self)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: videoQueue)
        try await stream.startCapture()

        self.streamOutput = output
        self.stream = stream
        isCapturing = true
    }

    func stopCapture() async {
        guard let stream else { return }
        self.stream = nil
        streamOutput = nil
        isCapturing = false
        do { try await stream.stopCapture() } catch { ssLog("stopCapture: \(error)") }
    }

    /// Moves the capture region (screen-local points, bottom-left origin).
    func updateCaptureRect(_ rect: CGRect) {
        guard let display else { return }
        sourceRect = convert(rect, on: display)
        scheduleConfigUpdate()
    }

    /// Changes the output pixel size (matches the virtual display).
    func setOutputSize(width: Int, height: Int) {
        outputSize = (width, height)
        scheduleConfigUpdate()
    }

    // MARK: - Private

    /// Drag events arrive faster than SCStream can reconfigure. Run one update
    /// at a time and always finish on the latest state, so updates can't land
    /// out of order.
    private func scheduleConfigUpdate() {
        guard isCapturing else { return }
        if updateInFlight { updatePending = true; return }
        updateInFlight = true
        Task {
            repeat {
                updatePending = false
                guard let stream else { break }
                do { try await stream.updateConfiguration(makeConfig()) }
                catch { ssLog("updateConfiguration: \(error)") }
            } while updatePending
            updateInFlight = false
        }
    }

    /// Screen-local (bottom-left origin) → display-relative (top-left origin).
    private func convert(_ rect: CGRect, on display: SCDisplay) -> CGRect {
        CGRect(x: rect.minX, y: display.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func makeConfig() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        // Output at the virtual display's pixel size. ScreenCaptureKit samples
        // the source at native (Retina) resolution, so text stays sharp, and
        // buffers stay a fixed size while the region is dragged.
        config.width = outputSize.width
        config.height = outputSize.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.backgroundColor = .black
        return config
    }
}

// MARK: - SCStreamDelegate

extension ScreenCaptureManager: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let stopped = ObjectIdentifier(stream)
        Task { @MainActor in
            guard let current = self.stream, ObjectIdentifier(current) == stopped else { return }
            ssLog("Stream stopped with error: \(error.localizedDescription)")
            self.stream = nil
            self.streamOutput = nil
            self.isCapturing = false
            self.onStopped?(error)
        }
    }
}

// MARK: - Stream Output

private final class StreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let onSurface: @Sendable (IOSurface) -> Void

    init(onSurface: @escaping @Sendable (IOSurface) -> Void) {
        self.onSurface = onSurface
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .screen, sampleBuffer.isValid else { return }

        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachment = attachments.first,
              let statusRaw = attachment[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete else {
            return
        }

        guard let pixelBuffer = sampleBuffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else {
            return
        }

        onSurface(unsafeBitCast(surface, to: IOSurface.self))
    }
}

// MARK: - Errors

enum CaptureError: LocalizedError {
    case noDisplayFound

    var errorDescription: String? {
        switch self {
        case .noDisplayFound: return "The selected display isn't available for capture."
        }
    }
}
