import CoreGraphics
import Foundation
import UIKit

/// Thread-safe frame bus distributing decoded Ricoh 360 live preview frames
/// from `Ricoh360CameraPlugin` to any active `Ricoh360SurfaceProducer`.
public final class Ricoh360FrameBus {
    public static let shared = Ricoh360FrameBus()

    private let lock = NSLock()
    private var listeners: [UUID: (CGImage) -> Void] = [:]
    private var cachedLatestFrame: CGImage?

    private init() {}

    @discardableResult
    public func addListener(_ handler: @escaping (CGImage) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        listeners[id] = handler
        lock.unlock()
        return id
    }

    public func removeListener(_ id: UUID) {
        lock.lock()
        listeners.removeValue(forKey: id)
        lock.unlock()
    }

    public func publish(image: UIImage) {
        if let cgImage = image.cgImage {
            publish(cgImage: cgImage)
        }
    }

    public func publish(cgImage: CGImage) {
        lock.lock()
        cachedLatestFrame = cgImage
        let activeListeners = Array(listeners.values)
        lock.unlock()

        for listener in activeListeners {
            listener(cgImage)
        }
    }

    func clearLatestFrame() {
        lock.lock()
        cachedLatestFrame = nil
        lock.unlock()
    }

    public func latestFrame() -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return cachedLatestFrame
    }
}
