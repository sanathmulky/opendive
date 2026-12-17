import CoreGraphics
import Foundation

/// Live performance telemetry for the last run and rolling averages, surfaced in Settings.
public struct LatencySnapshot: Codable, Equatable, Sendable {
    public var lastMode: String = "—"
    public var prewarmHit: Bool = false
    public var connectMs: Int?
    public var captureMs: Int?
    public var jpegKB: Int?
    public var firstToolCallMs: Int?
    public var settleMs: Int?
    public var instantMs: Int?
    public var totalRuns: Int = 0
    public var prewarmHits: Int = 0
    public var instantRuns: Int = 0
    public var updatedAt: Date = Date()

    public init() {}
}

public struct LocalBenchmarkResult: Sendable {
    public let width: Int
    public let height: Int
    public let jpegKB: Int
    public let jpegEncodeMs: Double
    public let frameDiffMs: Double
    public let packetMs: Double
    public let captureMs: Double?
    public let cachedCaptureMs: Double?
}

@MainActor public final class LatencyTracker {
    public static let shared = LatencyTracker()
    private static let key = "latencySnapshotV1"

    public private(set) var snapshot: LatencySnapshot
    public var onUpdate: ((LatencySnapshot) -> Void)?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(LatencySnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = LatencySnapshot()
        }
    }

    public func recordInstant(ms: Int) {
        snapshot.lastMode = "Instant Local"
        snapshot.prewarmHit = false
        snapshot.instantMs = ms
        snapshot.connectMs = 0
        snapshot.captureMs = 0
        snapshot.firstToolCallMs = ms
        snapshot.totalRuns += 1
        snapshot.instantRuns += 1
        snapshot.updatedAt = Date()
        persist()
    }

    public func recordSessionStart(mode: String, prewarmHit: Bool, connectMs: Int, captureMs: Int, jpegBytes: Int) {
        snapshot.lastMode = mode
        snapshot.prewarmHit = prewarmHit
        snapshot.connectMs = connectMs
        snapshot.captureMs = captureMs
        snapshot.jpegKB = max(1, jpegBytes / 1024)
        snapshot.totalRuns += 1
        if prewarmHit { snapshot.prewarmHits += 1 }
        snapshot.updatedAt = Date()
        persist()
    }

    public func recordFirstToolCall(ms: Int) {
        snapshot.firstToolCallMs = ms
        snapshot.updatedAt = Date()
        persist()
    }

    public func recordSettle(ms: Int, jpegBytes: Int) {
        snapshot.settleMs = ms
        snapshot.jpegKB = max(1, jpegBytes / 1024)
        snapshot.updatedAt = Date()
        persist()
    }

    public func reset() {
        snapshot = LatencySnapshot()
        UserDefaults.standard.removeObject(forKey: Self.key)
        onUpdate?(snapshot)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
        onUpdate?(snapshot)
    }

    /// Runs a fast non-invasive local benchmark (JPEG encode, FrameDiff, packet build, and optional ScreenCapture).
    public static func runLocalBenchmark() async -> LocalBenchmarkResult {
        let w = PerformanceConfig.captureMaxWidth
        let h = Int(Double(w) * 9.0 / 16.0)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)

        // Generate a realistic textured test frame off the main actor.
        let bench = await Task.detached(priority: .userInitiated) { () -> (Int, Double, Double, Double) in
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            ctx.setFillColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1)
            ctx.fill(bounds)
            for i in 0..<24 {
                ctx.setFillColor(red: CGFloat(i % 6) / 6.0, green: 0.45, blue: 0.85, alpha: 0.7)
                ctx.fill(CGRect(x: CGFloat((i * 173) % max(1, w - 120)), y: CGFloat((i * 97) % max(1, h - 40)), width: 110, height: 32))
            }
            let image = ctx.makeImage()!

            func medianMs(_ runs: Int, _ body: () -> Void) -> Double {
                var samples: [Double] = []
                for _ in 0..<runs {
                    let t0 = ProcessInfo.processInfo.systemUptime
                    body()
                    samples.append((ProcessInfo.processInfo.systemUptime - t0) * 1000)
                }
                return samples.sorted()[samples.count / 2]
            }

            var encoded = Data()
            let jpegMs = medianMs(9) {
                encoded = ScreenCapture.encodeJPEG(image) ?? Data()
            }
            let f1 = Frame(image: image, bounds: bounds, displayID: 1)
            let f2 = Frame(image: image, bounds: bounds, displayID: 1)
            let region = FrameDiff.region(around: 500, 500, radius: 350)
            let diffMs = medianMs(9) {
                _ = FrameDiff.change(f1, f2, region: region)
            }
            let pktMs = medianMs(9) {
                _ = try? GeminiLive.framePacket(encoded, text: "observationID: 12345678", turnComplete: true)
            }
            return (max(1, encoded.count / 1024), jpegMs, diffMs, pktMs)
        }.value

        var capCold: Double?
        var capCached: Double?
        if CGPreflightScreenCaptureAccess() {
            let id = ScreenCapture.displayUnderPointer()
            let t0 = ProcessInfo.processInfo.systemUptime
            if (try? await ScreenCapture.capture(display: id)) != nil {
                capCold = (ProcessInfo.processInfo.systemUptime - t0) * 1000
                let t1 = ProcessInfo.processInfo.systemUptime
                if (try? await ScreenCapture.capture(display: id)) != nil {
                    capCached = (ProcessInfo.processInfo.systemUptime - t1) * 1000
                }
            }
        }

        return LocalBenchmarkResult(
            width: w, height: h, jpegKB: bench.0,
            jpegEncodeMs: bench.1, frameDiffMs: bench.2, packetMs: bench.3,
            captureMs: capCold, cachedCaptureMs: capCached
        )
    }
}
