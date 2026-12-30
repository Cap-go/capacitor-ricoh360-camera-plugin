import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
import UIKit
#if canImport(CapgoNativeSurfaceCore)
import CapgoNativeSurfaceCore
#elseif canImport(CapgoCapacitorNativeSurface)
import CapgoCapacitorNativeSurface
#endif

#if canImport(CapgoNativeSurfaceCore) || canImport(CapgoCapacitorNativeSurface)

/// Mode A GPU-to-Canvas live 360° preview producer (`ricoh360-preview`) for `@capgo/capacitor-native-surface`.
/// Receives decoded Ricoh Theta MJPEG frames from `Ricoh360FrameBus` and/or an optional direct
/// HTTP MJPEG stream URL (`options["url"]`), renders into a pooled BGRA `CVPixelBuffer`,
/// and pushes straight into VideoToolbox H.264 -> WebCodecs `<canvas>`.
public final class Ricoh360SurfaceProducer: NSObject, NativeSurfaceProducer {
    public let producerType = "ricoh360-preview"
    public var allowsDynamicBufferSize: Bool { true }

    private let renderQueue = DispatchQueue(
        label: "app.capgo.ricoh360.nativesurface",
        qos: .userInteractive
    )
    private let stateLock = NSLock()

    private weak var sink: NativeSurfaceSink?
    private var targetWidth: Int?
    private var targetHeight: Int?
    private var streamState = "idle"
    private var streamError: String?
    private var busListenerId: UUID?
    private var directStream: Ricoh360DirectMJPEGStream?

    private var isStopped = false
    private var isDraining = false
    private var pendingImage: CGImage?
    private var lastSubmittedImage: CGImage?

    private var pixelBufferPool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    deinit {
        detachSources()
    }

    public func start(config: NativeSurfaceConfig, sink: NativeSurfaceSink) throws {
        stop()

        stateLock.lock()
        targetWidth = config.options["sourceWidth"] == "true" ? nil : config.width
        targetHeight = config.options["sourceHeight"] == "true" ? nil : config.height
        self.sink = sink
        self.isStopped = false
        self.isDraining = false
        self.pendingImage = nil
        stateLock.unlock()

        let listenerId = Ricoh360FrameBus.shared.addListener { [weak self] cgImage in
            self?.enqueueFrame(cgImage)
        }
        stateLock.lock()
        self.busListenerId = listenerId
        stateLock.unlock()

        if let latest = Ricoh360FrameBus.shared.latestFrame() {
            enqueueFrame(latest)
        }

        if let urlString = config.options["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !urlString.isEmpty {
            if !startDirectStream(urlString: urlString, method: config.options["method"]) {
                stateLock.lock()
                streamState = "error"
                streamError = "Invalid stream URL"
                stateLock.unlock()
            }
        }
    }

    private func detachSources() {
        stateLock.lock()
        isStopped = true
        let listenerId = busListenerId
        busListenerId = nil
        let stream = directStream
        directStream = nil
        pendingImage = nil
        lastSubmittedImage = nil
        sink = nil
        streamState = "idle"
        streamError = nil
        stateLock.unlock()

        if let listenerId {
            Ricoh360FrameBus.shared.removeListener(listenerId)
        }
        stream?.stop()
    }

    public func stop() {
        detachSources()
        renderQueue.async { [weak self] in
            self?.pixelBufferPool = nil
            self?.poolWidth = 0
            self?.poolHeight = 0
        }
    }

    public func handleCommand(_ command: String, payload: [String: String]) -> [String: Any]? {
        switch command {
        case "setUrl", "connect":
            guard let urlString = payload["url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  startDirectStream(urlString: urlString, method: payload["method"]) else {
                return ["connected": false]
            }
            return ["connected": true, "url": urlString]
        case "getStatus":
            stateLock.lock()
            defer { stateLock.unlock() }
            var status = ["state": streamState]
            status["error"] = streamError
            return status
        case "disconnect", "stopStream":
            stopDirectStream()
            return ["connected": false]
        case "refresh", "requestKeyFrame":
            stateLock.lock()
            let image = lastSubmittedImage ?? Ricoh360FrameBus.shared.latestFrame()
            let activeSink = sink
            stateLock.unlock()
            activeSink?.requestKeyFrame()
            if let image {
                enqueueFrame(image)
            }
            return ["ok": true]
        default:
            return nil
        }
    }

    private func startDirectStream(urlString: String, method: String?) -> Bool {
        guard let request = Ricoh360DirectMJPEGStream.buildStreamRequest(urlString: urlString, method: method) else {
            return false
        }

        let stream = Ricoh360DirectMJPEGStream(request: request, onError: { [weak self] source, error in
            guard let self else { return }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            guard source === self.directStream else { return }
            self.streamState = "error"
            self.streamError = error
        }, onFrame: { [weak self] source, cgImage in
            self?.enqueueFrame(cgImage, source: source)
        })
        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return false
        }
        let previous = directStream
        directStream = stream
        streamState = "connecting"
        streamError = nil
        stream.start()
        stateLock.unlock()
        previous?.stop()
        return true
    }

    private func stopDirectStream() {
        stateLock.lock()
        let stream = directStream
        directStream = nil
        streamState = "idle"
        streamError = nil
        stateLock.unlock()
        stream?.stop()
    }

    private func enqueueFrame(_ cgImage: CGImage, source: Ricoh360DirectMJPEGStream? = nil) {
        stateLock.lock()
        guard !isStopped, source == nil || source === directStream else {
            stateLock.unlock()
            return
        }
        if source != nil {
            streamState = "streaming"
            streamError = nil
        }
        pendingImage = cgImage
        lastSubmittedImage = cgImage
        if isDraining {
            stateLock.unlock()
            return
        }
        isDraining = true
        stateLock.unlock()

        renderQueue.async { [weak self] in
            self?.drainFrames()
        }
    }

    public func resize(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        stateLock.lock()
        targetWidth = width
        targetHeight = height
        stateLock.unlock()
    }

    private func drainFrames() {
        while true {
            stateLock.lock()
            guard !isStopped, let image = pendingImage, let activeSink = sink else {
                isDraining = false
                pendingImage = nil
                stateLock.unlock()
                return
            }
            let width = targetWidth
            let height = targetHeight
            pendingImage = nil
            stateLock.unlock()

            if let pixelBuffer = makePixelBuffer(from: image, targetWidth: width, targetHeight: height) {
                activeSink.pushPixelBuffer(pixelBuffer, presentationTimeMs: CACurrentMediaTime() * 1000.0)
            }
        }
    }

    private func makePixelBuffer(from cgImage: CGImage, targetWidth: Int?, targetHeight: Int?) -> CVPixelBuffer? {
        let aspect = Double(cgImage.width) / Double(cgImage.height)
        let requestedWidth = targetWidth ?? targetHeight.map { Int(Double($0) * aspect) } ?? cgImage.width
        let requestedHeight = targetHeight ?? targetWidth.map { Int(Double($0) / aspect) } ?? cgImage.height
        let width = max(64, (requestedWidth / 2) * 2)
        let height = max(64, (requestedHeight / 2) * 2)
        guard let pixelBuffer = allocatePixelBuffer(width: width, height: height) else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return nil
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }

    private func allocatePixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pixelBufferPool == nil || poolWidth != width || poolHeight != height {
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
            guard status == kCVReturnSuccess else {
                return nil
            }
            pixelBufferPool = pool
            poolWidth = width
            poolHeight = height
        }

        guard let pool = pixelBufferPool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        guard status == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }
}

#endif
