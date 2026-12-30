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
    private var config: NativeSurfaceConfig?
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
        self.config = config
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
            startDirectStream(urlString: urlString, method: config.options["method"])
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
        config = nil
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
                  !urlString.isEmpty else {
                return ["connected": false]
            }
            startDirectStream(urlString: urlString, method: payload["method"])
            return ["connected": true, "url": urlString]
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

    private func startDirectStream(urlString: String, method: String?) {
        guard let request = buildStreamRequest(urlString: urlString, method: method) else {
            return
        }

        let stream = Ricoh360DirectMJPEGStream(request: request) { [weak self] source, cgImage in
            self?.enqueueFrame(cgImage, source: source)
        }
        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return
        }
        let previous = directStream
        directStream = stream
        stream.start()
        stateLock.unlock()
        previous?.stop()
    }

    private func stopDirectStream() {
        stateLock.lock()
        let stream = directStream
        directStream = nil
        stateLock.unlock()
        stream?.stop()
    }

    private func buildStreamRequest(urlString: String, method: String?) -> URLRequest? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let initialUrl = URL(string: trimmed) else { return nil }

        let explicitMethod = method?.uppercased()
        let normalizedPath = initialUrl.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isOscRoot = normalizedPath.isEmpty
        let isOscExecute = normalizedPath.hasSuffix("osc/commands/execute")

        if explicitMethod == "GET" {
            var req = URLRequest(url: initialUrl)
            req.httpMethod = "GET"
            return req
        }

        if isOscRoot || isOscExecute {
            let targetUrl: URL
            if isOscRoot {
                let base = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
                guard let oscUrl = URL(string: "\(base)/osc/commands/execute") else { return nil }
                targetUrl = oscUrl
            } else {
                targetUrl = initialUrl
            }
            var req = URLRequest(url: targetUrl)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.httpBody = try? JSONEncoder().encode(["name": "camera.getLivePreview"])
            return req
        }

        var req = URLRequest(url: initialUrl)
        req.httpMethod = explicitMethod ?? "GET"
        return req
    }

    private func enqueueFrame(_ cgImage: CGImage, source: Ricoh360DirectMJPEGStream? = nil) {
        stateLock.lock()
        guard !isStopped, source == nil || source === directStream else {
            stateLock.unlock()
            return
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

    private func drainFrames() {
        while true {
            stateLock.lock()
            guard !isStopped, let image = pendingImage, let activeSink = sink, let config else {
                isDraining = false
                pendingImage = nil
                stateLock.unlock()
                return
            }
            pendingImage = nil
            stateLock.unlock()

            if let pixelBuffer = makePixelBuffer(from: image, config: config) {
                activeSink.pushPixelBuffer(pixelBuffer, presentationTimeMs: CACurrentMediaTime() * 1000.0)
            }
        }
    }

    private func makePixelBuffer(from cgImage: CGImage, config: NativeSurfaceConfig) -> CVPixelBuffer? {
        // The JS client supplies canvas dimensions even when the caller omitted a size.
        let targetWidth = config.options["sourceWidth"] == "true" ? cgImage.width : config.width
        let targetHeight = config.options["sourceHeight"] == "true" ? cgImage.height : config.height
        let width = max(64, (targetWidth / 2) * 2)
        let height = max(64, (targetHeight / 2) * 2)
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

/// Lightweight HTTP MJPEG reader for direct `options["url"]` streaming on iOS.
private final class Ricoh360DirectMJPEGStream: NSObject, URLSessionDataDelegate {
    private static let startMarker = Data([0xFF, 0xD8])
    private static let endMarker = Data([0xFF, 0xD9])
    private static let maxBufferBytes = 8 * 1024 * 1024

    private let request: URLRequest
    private let onFrame: (Ricoh360DirectMJPEGStream, CGImage) -> Void
    private let decodeQueue = DispatchQueue(label: "app.capgo.ricoh360.mjpeg.decode", qos: .userInitiated)
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.capgo.ricoh360.mjpeg.session"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()

    init(request: URLRequest, onFrame: @escaping (Ricoh360DirectMJPEGStream, CGImage) -> Void) {
        self.request = request
        self.onFrame = onFrame
        super.init()
    }

    func start() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
        self.session = session
        let dataTask = session.dataTask(with: request)
        self.task = dataTask
        dataTask.resume()
    }

    func stop() {
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let response = dataTask.response as? HTTPURLResponse,
              (200...299).contains(response.statusCode) else {
            return
        }

        if buffer.count + data.count > Self.maxBufferBytes {
            buffer.removeAll(keepingCapacity: true)
        }
        buffer.append(data)

        extractFrames()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.invalidateAndCancel()
    }

    private func extractFrames() {
        while true {
            guard let startRange = buffer.range(of: Self.startMarker) else {
                if buffer.count > 1 {
                    buffer.removeSubrange(buffer.startIndex..<(buffer.endIndex - 1))
                }
                return
            }

            if startRange.lowerBound > buffer.startIndex {
                buffer.removeSubrange(buffer.startIndex..<startRange.lowerBound)
            }

            let searchStart = buffer.index(buffer.startIndex, offsetBy: 2, limitedBy: buffer.endIndex) ?? buffer.endIndex
            guard searchStart < buffer.endIndex,
                  let endRange = buffer.range(of: Self.endMarker, options: [], in: searchStart..<buffer.endIndex) else {
                return
            }

            let frameData = Data(buffer[buffer.startIndex..<endRange.upperBound])
            buffer.removeSubrange(buffer.startIndex..<endRange.upperBound)
            decodeAndEmit(frameData)
        }
    }

    private func decodeAndEmit(_ frameData: Data) {
        decodeQueue.async { [weak self] in
            guard let self,
                  let provider = CGDataProvider(data: frameData as CFData),
                  let cgImage = CGImage(
                    jpegDataProviderSource: provider,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                  ) else {
                return
            }
            self.onFrame(self, cgImage)
        }
    }
}

#endif
