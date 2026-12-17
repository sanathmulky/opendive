import Foundation

/// Cursor motion & input timing profiles.
public enum CursorSpeedProfile: String, CaseIterable, Sendable {
    case instant
    case turbo
    case snappy
    case balanced
    case deliberate

    public var title: String {
        switch self {
        case .instant: return "Instant"
        case .turbo: return "Turbo"
        case .snappy: return "Snappy"
        case .balanced: return "Balanced"
        case .deliberate: return "Deliberate"
        }
    }

    public var summary: String {
        switch self {
        case .instant: return "0 ms teleport · fastest possible clicks"
        case .turbo: return "Ultra-fast visible glide (~80 ms) · recommended"
        case .snappy: return "Crisp visible glide (~160 ms)"
        case .balanced: return "Original smooth hand-like motion"
        case .deliberate: return "Slow, careful cursor movement"
        }
    }

    /// Motion rate used in `InputDriver.motionDuration` (higher = faster; `nil` = 0 ms instant).
    public var motionRate: Double? {
        switch self {
        case .instant: return nil
        case .turbo: return 8000
        case .snappy: return 4800
        case .balanced: return 2400
        case .deliberate: return 900
        }
    }

    /// Upper bound on cursor travel time in seconds.
    public var maxMotionDuration: Double {
        switch self {
        case .instant: return 0
        case .turbo: return 0.16
        case .snappy: return 0.28
        case .balanced: return 1.2
        case .deliberate: return 1.2
        }
    }

    /// Maximum lateral arc bow in points (smaller at high speed for direct precision).
    public var maxBow: Double {
        switch self {
        case .instant: return 0
        case .turbo: return 14
        case .snappy: return 24
        case .balanced, .deliberate: return 40
        }
    }

    /// Drag motion rate (dragging stays slightly slower than free travel so apps track it).
    public var dragRate: Double {
        switch self {
        case .instant: return 5500
        case .turbo: return 4200
        case .snappy: return 2600
        case .balanced: return 1400
        case .deliberate: return 900
        }
    }

    public var hoverSettleNs: UInt64 {
        switch self {
        case .instant: return 10_000_000
        case .turbo: return 18_000_000
        case .snappy: return 32_000_000
        case .balanced, .deliberate: return 70_000_000
        }
    }

    public var clickHoldNs: UInt64 {
        switch self {
        case .instant: return 14_000_000
        case .turbo: return 18_000_000
        case .snappy: return 22_000_000
        case .balanced, .deliberate: return 30_000_000
        }
    }

    public var doubleClickGapNs: UInt64 {
        switch self {
        case .instant: return 30_000_000
        case .turbo: return 40_000_000
        case .snappy: return 50_000_000
        case .balanced, .deliberate: return 60_000_000
        }
    }

    public var keyHoldNs: UInt64 {
        switch self {
        case .instant: return 12_000_000
        case .turbo: return 16_000_000
        case .snappy: return 20_000_000
        case .balanced, .deliberate: return 25_000_000
        }
    }

    public var keyRepeatGapNs: UInt64 {
        switch self {
        case .instant: return 45_000_000
        case .turbo: return 65_000_000
        case .snappy: return 95_000_000
        case .balanced, .deliberate: return 140_000_000
        }
    }

    public var keyTrailingNs: UInt64 {
        switch self {
        case .instant: return 12_000_000
        case .turbo: return 18_000_000
        case .snappy: return 25_000_000
        case .balanced, .deliberate: return 40_000_000
        }
    }

    public var typeChunkDelayNs: UInt64 {
        switch self {
        case .instant: return 2_000_000
        case .turbo: return 4_000_000
        case .snappy: return 6_000_000
        case .balanced, .deliberate: return 10_000_000
        }
    }

    public var scrollLineDelayNs: UInt64 {
        switch self {
        case .instant: return 10_000_000
        case .turbo: return 14_000_000
        case .snappy: return 20_000_000
        case .balanced, .deliberate: return 30_000_000
        }
    }

    public var dragPreMoveNs: UInt64 {
        switch self {
        case .instant: return 25_000_000
        case .turbo: return 40_000_000
        case .snappy: return 60_000_000
        case .balanced, .deliberate: return 90_000_000
        }
    }

    public var dragPostMoveNs: UInt64 {
        switch self {
        case .instant: return 20_000_000
        case .turbo: return 30_000_000
        case .snappy: return 45_000_000
        case .balanced, .deliberate: return 60_000_000
        }
    }
}

/// Central UserDefaults-backed configuration shared by DiveKit and the Settings UI.
public enum PerformanceConfig {
    public static let availableModels = [
        "gemini-4-live",
        "gemini-3.8-live",
        "gemini-3.8-live-extended-thinking",
        "gemini-3.1-flash-live-preview",
    ]

    public static let mediaResolutions = ["LOW", "MEDIUM", "HIGH"]
    public static let thinkingLevels = ["AUTO", "LOW", "MEDIUM", "HIGH"]

    private static var d: UserDefaults { .standard }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        d.object(forKey: key) as? Bool ?? fallback
    }

    private static func double(_ key: String, default fallback: Double) -> Double {
        d.object(forKey: key) as? Double ?? fallback
    }

    private static func int(_ key: String, default fallback: Int) -> Int {
        d.object(forKey: key) as? Int ?? fallback
    }

    public static var model: String {
        get {
            let v = d.string(forKey: "model")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? "gemini-4-live" : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "model") }
    }

    public static var mediaResolution: String {
        get {
            let v = (d.string(forKey: "mediaResolution") ?? "MEDIUM").uppercased()
            return mediaResolutions.contains(v) ? v : "MEDIUM"
        }
        set { d.set(newValue.uppercased(), forKey: "mediaResolution") }
    }

    /// "AUTO" = omit thinkingConfig (recommended for Gemini Live), or "LOW" / "MEDIUM" / "HIGH".
    public static var thinkingLevel: String {
        get {
            let v = (d.string(forKey: "thinkingLevel") ?? "AUTO").uppercased()
            return thinkingLevels.contains(v) ? v : "AUTO"
        }
        set { d.set(newValue.uppercased(), forKey: "thinkingLevel") }
    }

    public static var cursorSpeed: CursorSpeedProfile {
        get { CursorSpeedProfile(rawValue: d.string(forKey: "cursorSpeedProfile") ?? "") ?? .turbo }
        set { d.set(newValue.rawValue, forKey: "cursorSpeedProfile") }
    }

    public static var predictivePrewarm: Bool {
        get { bool("predictivePrewarm", default: true) }
        set { d.set(newValue, forKey: "predictivePrewarm") }
    }

    public static var instantLocalCommands: Bool {
        get { bool("instantLocalCommands", default: true) }
        set { d.set(newValue, forKey: "instantLocalCommands") }
    }

    public static var fastTargetCheck: Bool {
        get { bool("fastTargetCheck", default: true) }
        set { d.set(newValue, forKey: "fastTargetCheck") }
    }

    public static var proactiveSpeechCapture: Bool {
        get { bool("proactiveSpeechCapture", default: true) }
        set { d.set(newValue, forKey: "proactiveSpeechCapture") }
    }

    public static var axButtonHints: Bool {
        get { bool("axButtonHints", default: true) }
        set { d.set(newValue, forKey: "axButtonHints") }
    }

    public static var settleSeconds: Double {
        get { min(2.0, max(0.15, double("settle", default: 0.45))) }
        set { d.set(min(2.0, max(0.15, newValue)), forKey: "settle") }
    }

    public static var captureMaxWidth: Int {
        get {
            let v = int("captureMaxWidth", default: 1280)
            return min(1920, max(800, v))
        }
        set { d.set(min(1920, max(800, newValue)), forKey: "captureMaxWidth") }
    }

    public static var jpegQuality: Double {
        get { min(0.95, max(0.4, double("jpegQuality", default: 0.68))) }
        set { d.set(min(0.95, max(0.4, newValue)), forKey: "jpegQuality") }
    }

    public static var silenceMs: Int {
        get { min(1000, max(120, int("silenceMs", default: 220))) }
        set { d.set(min(1000, max(120, newValue)), forKey: "silenceMs") }
    }

    public static var maxSteps: Int {
        get { min(120, max(10, int("maxSteps", default: 60))) }
        set { d.set(min(120, max(10, newValue)), forKey: "maxSteps") }
    }

    public static var voiceReplies: Bool {
        get { bool("voiceReplies", default: false) }
        set { d.set(newValue, forKey: "voiceReplies") }
    }

    public static var voiceProcessing: Bool {
        get { bool("voiceProcessing", default: false) }
        set { d.set(newValue, forKey: "voiceProcessing") }
    }

    public static var systemCursorTakeover: Bool {
        get { bool("systemCursorTakeover", default: false) }
        set { d.set(newValue, forKey: "systemCursorTakeover") }
    }

    public static var pinSessionPanel: Bool {
        get { bool("pinSessionPanel", default: false) }
        set { d.set(newValue, forKey: "pinSessionPanel") }
    }

    public static var shareStartingAppOnly: Bool {
        get { bool("shareStartingAppOnly", default: false) }
        set { d.set(newValue, forKey: "shareStartingAppOnly") }
    }

    public static var shareStartingDisplayOnly: Bool {
        get { bool("shareStartingDisplayOnly", default: false) }
        set { d.set(newValue, forKey: "shareStartingDisplayOnly") }
    }

    public static func resetToFastDefaults() {
        model = "gemini-4-live"
        mediaResolution = "MEDIUM"
        thinkingLevel = "AUTO"
        cursorSpeed = .turbo
        predictivePrewarm = true
        instantLocalCommands = true
        fastTargetCheck = true
        proactiveSpeechCapture = true
        axButtonHints = true
        settleSeconds = 0.45
        captureMaxWidth = 1280
        jpegQuality = 0.68
        silenceMs = 220
        maxSteps = 60
        voiceReplies = false
        voiceProcessing = false
    }
}
