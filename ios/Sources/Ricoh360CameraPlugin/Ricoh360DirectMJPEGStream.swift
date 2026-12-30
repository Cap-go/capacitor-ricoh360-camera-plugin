import CoreGraphics
import Foundation

/// HTTP MJPEG reader shared by live preview and direct native surfaces.
final class Ricoh360DirectMJPEGStream: NSObject, URLSessionDataDelegate {
    private static let startMarker = Data([0xFF, 0xD8])
    private static let endMarker = Data([0xFF, 0xD9])
    private static let maxBufferBytes = 8 * 1024 * 1024

    private let request: URLRequest
    private let onFrame: (Ricoh360DirectMJPEGStream, CGImage) -> Void
    private let onError: (Ricoh360DirectMJPEGStream, String) -> Void
    private let streamQueue = DispatchQueue(label: "app.capgo.ricoh360.mjpeg.stream", qos: .userInitiated)
    private var receivedFrame = false
    // Start the budget at creation so it includes shared preview permission preflight.
    private let deadline = DispatchTime.now() + 10
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.capgo.ricoh360.mjpeg.session"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var buffer = Data()

    init(request: URLRequest,
         onError: @escaping (Ricoh360DirectMJPEGStream, String) -> Void,
         onFrame: @escaping (Ricoh360DirectMJPEGStream, CGImage) -> Void) {
        self.request = request
        self.onFrame = onFrame
        self.onError = onError
        super.init()
        delegateQueue.underlyingQueue = streamQueue
    }

    static func buildStreamRequest(urlString: String, method: String?) -> URLRequest? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let initialUrl = URL(string: trimmed),
              let scheme = initialUrl.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = initialUrl.host, !host.isEmpty,
              (initialUrl.port ?? 0) <= 65535 else { return nil }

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
                targetUrl = initialUrl.appendingPathComponent("osc/commands/execute")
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

    func start() {
        streamQueue.async { [self] in
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 10
            // Let the bounded retry loop handle connectivity errors before the first-frame deadline.
            config.waitsForConnectivity = false
            // Keep the finite default resource timeout. A 10s resource cap would also end healthy streams.
            session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
            // Bound connectivity waits and retries together while iOS prompts for local network access.
            streamQueue.asyncAfter(deadline: deadline) { [weak self] in
                guard let self, !self.receivedFrame else { return }
                self.finish("Timed out waiting for the first MJPEG frame")
            }
            connect()
        }
    }

    private func connect() {
        guard let session, DispatchTime.now() < deadline else { return }
        buffer.removeAll(keepingCapacity: true)
        task = session.dataTask(with: request)
        task?.resume()
    }

    func stop() {
        streamQueue.async { [self] in finish(nil) }
    }

    private func finish(_ error: String?) {
        guard let session else { return }
        self.session = nil
        task = nil
        session.invalidateAndCancel()
        if let error { onError(self, error) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard dataTask === task, let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        guard (200...299).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish("HTTP \(http.statusCode)")
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        if buffer.count + data.count > Self.maxBufferBytes {
            buffer.removeAll(keepingCapacity: true)
        }
        buffer.append(data)

        extractFrames()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task else { return }
        if !receivedFrame, let urlError = error as? URLError,
           [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost].contains(urlError.code),
           DispatchTime.now() + .milliseconds(500) < deadline {
            self.task = nil
            streamQueue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in self?.connect() }
            return
        }
        finish(error?.localizedDescription ?? "Stream ended")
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
        guard let provider = CGDataProvider(data: frameData as CFData),
              let image = CGImage(jpegDataProviderSource: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else {
            onError(self, "Invalid JPEG frame")
            return
        }
        receivedFrame = true
        onFrame(self, image)
    }
}
