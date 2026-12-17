import AppKit

/// Fast, deterministic local command prediction for unambiguous safe actions.
/// Executes in <50 ms without opening a model turn or capturing a screenshot.
public enum PredictiveCommands {
    public struct Match: Sendable {
        public let lines: [String]
        public let summary: String
    }

    // Any multi-step or risky phrasing always falls through to Gemini Live.
    private static let complexMarkers = [
        " and ", " then ", " after ", " before ", " until ", " while ", " search ", " click ",
        " type ", " write ", " enter ", " send ", " delete ", " remove ", " buy ", " pay ",
        " close ", " quit ", " kill ", " submit ", " login ", " password ", " find ", " look ",
        " check ", " explain ", " summarize ", " read ", " what ", " where ", " why ", " how ",
    ]

    public static func match(_ raw: String) -> Match? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }
        let lower = trimmed.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let padded = " \(lower) "
        if complexMarkers.contains(where: { padded.contains($0) }) { return nil }

        // Scrolling
        if let m = matchScroll(lower) { return m }

        // Safe navigation & editing shortcuts
        switch lower {
        case "page down", "pgdn":
            return Match(lines: ["press pagedown"], summary: "Paged down")
        case "page up", "pgup":
            return Match(lines: ["press pageup"], summary: "Paged up")
        case "scroll to top", "go to top", "top of page":
            return Match(lines: ["press cmd+up"], summary: "Scrolled to top")
        case "scroll to bottom", "go to bottom", "bottom of page":
            return Match(lines: ["press cmd+down"], summary: "Scrolled to bottom")
        case "next tab", "switch tab", "tab right":
            return Match(lines: ["press ctrl+tab"], summary: "Switched to next tab")
        case "previous tab", "prev tab", "last tab", "tab left":
            return Match(lines: ["press ctrl+shift+tab"], summary: "Switched to previous tab")
        case "new tab", "open new tab":
            return Match(lines: ["press cmd+t"], summary: "Opened new tab")
        case "reopen tab", "reopen closed tab":
            return Match(lines: ["press cmd+shift+t"], summary: "Reopened closed tab")
        case "go back", "back":
            return Match(lines: ["press cmd+["], summary: "Navigated back")
        case "go forward", "forward":
            return Match(lines: ["press cmd+]"], summary: "Navigated forward")
        case "reload", "refresh", "reload page", "refresh page":
            return Match(lines: ["press cmd+r"], summary: "Reloaded")
        case "zoom in", "bigger":
            return Match(lines: ["press cmd+="], summary: "Zoomed in")
        case "zoom out", "smaller":
            return Match(lines: ["press cmd+-"], summary: "Zoomed out")
        case "reset zoom", "actual size":
            return Match(lines: ["press cmd+0"], summary: "Reset zoom")
        case "copy", "copy this", "copy selection":
            return Match(lines: ["press cmd+c"], summary: "Copied")
        case "paste", "paste here":
            return Match(lines: ["press cmd+v"], summary: "Pasted")
        case "undo":
            return Match(lines: ["press cmd+z"], summary: "Undid last action")
        case "redo":
            return Match(lines: ["press cmd+shift+z"], summary: "Redid action")
        case "select all":
            return Match(lines: ["press cmd+a"], summary: "Selected all")
        case "switch app", "next app":
            return Match(lines: ["press cmd+tab"], summary: "Switched app")
        case "next window", "switch window":
            return Match(lines: ["press cmd+`"], summary: "Switched window")
        case "minimize", "minimize window":
            return Match(lines: ["press cmd+m"], summary: "Minimized window")
        default:
            break
        }

        // Single direct app launch: "open safari", "launch terminal", "switch to chrome"
        for prefix in ["open ", "launch ", "switch to "] where lower.hasPrefix(prefix) {
            let appName = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
            let words = appName.split(separator: " ")
            guard !appName.isEmpty, words.count <= 3,
                  !appName.contains("."), !appName.contains("/"), !appName.contains(":"),
                  !["a", "the", "my", "this", "that", "it", "link", "tab", "window", "file", "folder"].contains(appName.lowercased()) else {
                return nil
            }
            return Match(lines: ["open \(appName)"], summary: "Opened \(appName)")
        }

        return nil
    }

    private static func matchScroll(_ lower: String) -> Match? {
        guard lower.hasPrefix("scroll ") else { return nil }
        let parts = lower.dropFirst("scroll ".count).split(separator: " ").map(String.init)
        guard let dir = parts.first, ["up", "down", "left", "right"].contains(dir) else { return nil }
        var amount = 6
        if parts.count == 2 {
            if let n = Int(parts[1]), n >= 1, n <= 30 { amount = n }
            else if parts[1] == "more" || parts[1] == "further" { amount = 10 }
            else if parts[1] == "slightly" { amount = 3 }
            else { return nil }
        } else if parts.count == 3 {
            let tail = parts[1] + " " + parts[2]
            if tail == "a bit" || tail == "a little" { amount = 3 }
            else if tail == "a lot" { amount = 12 }
            else { return nil }
        } else if parts.count > 3 {
            return nil
        }
        let dy: Int
        let dx: Int
        switch dir {
        case "down": dy = amount * 55; dx = 0
        case "up": dy = -amount * 55; dx = 0
        case "right": dy = 0; dx = amount * 55
        default: dy = 0; dx = -amount * 55
        }
        return Match(lines: ["scroll \(dy),\(dx)"], summary: "Scrolled \(dir)")
    }
}

/// Pre-connects a warm Gemini Live WebSocket and pre-captures the current display while
/// the user opens the composer or types, eliminating cold-start latency on submit.
@MainActor final class SessionWarmer {
    struct WarmSlot {
        let model: String
        let mediaResolution: String
        let thinkingBudget: Int
        let live: GeminiLive
        let createdAt: TimeInterval
        var isReady: Bool
        var readyTask: Task<Void, Never>?
        var frame: Frame?
        var frameTask: Task<Void, Never>?
        var expireTask: Task<Void, Never>?
    }

    private var slot: WarmSlot?
    /// Warm sessions expire automatically if unused so no live connection lingers idle.
    private let ttlSeconds: TimeInterval = 35

    func prewarm(model: String, system: String) {
        guard PerformanceConfig.predictivePrewarm else { discard(); return }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
              let key = Credentials.geminiKey() else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let resolution = PerformanceConfig.mediaResolution
        let budget = PerformanceConfig.thinkingBudget

        // Reuse existing warm socket if still fresh and matching settings; just refresh screenshot if stale.
        if var existing = slot,
           existing.model == model,
           existing.mediaResolution == resolution,
           existing.thinkingBudget == budget,
           now - existing.createdAt < ttlSeconds - 5,
           !existing.live.isClosed {
            if existing.frame.map({ now - $0.capturedAt > 1.8 }) ?? true {
                refreshFrame(for: &existing)
            }
            slot = existing
            return
        }

        discard()

        let live = GeminiLive(apiKey: key, model: model, system: system)
        live.connect()

        var fresh = WarmSlot(
            model: model,
            mediaResolution: resolution,
            thinkingBudget: budget,
            live: live,
            createdAt: now,
            isReady: false
        )

        // Pre-capture & pre-encode JPEG on a background task immediately.
        refreshFrame(for: &fresh)

        // Auto-expire if user closes composer or leaves it idle.
        fresh.expireTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.ttlSeconds ?? 35))
            guard !Task.isCancelled else { return }
            self?.discard()
        }

        slot = fresh
    }

    private func refreshFrame(for target: inout WarmSlot) {
        target.frameTask?.cancel()
        let display = ScreenCapture.displayUnderPointer()
        target.frameTask = Task { [weak self] in
            guard let frame = try? await ScreenCapture.capture(display: display) else { return }
            await frame.prepareJPEG()
            guard !Task.isCancelled else { return }
            self?.storeFrame(frame)
        }
    }

    private func storeFrame(_ frame: Frame) {
        guard slot != nil else { return }
        slot?.frame = frame
    }

    /// Takes the warm live socket and freshest pre-captured frame if still valid.
    func take(model: String) -> (live: GeminiLive, frame: Frame?)? {
        guard let current = slot else { return nil }
        slot = nil
        current.expireTask?.cancel()
        current.frameTask?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        guard current.model == model,
              current.mediaResolution == PerformanceConfig.mediaResolution,
              current.thinkingBudget == PerformanceConfig.thinkingBudget,
              now - current.createdAt < ttlSeconds,
              !current.live.isClosed else {
            current.live.close(nil)
            return nil
        }
        let usableFrame: Frame?
        if let f = current.frame,
           now - f.capturedAt < 2.2,
           f.displayID == ScreenCapture.displayUnderPointer(),
           f.frontPID == NSWorkspace.shared.frontmostApplication?.processIdentifier {
            usableFrame = f
        } else {
            usableFrame = nil
        }
        return (current.live, usableFrame)
    }

    func discard() {
        guard let current = slot else { return }
        slot = nil
        current.expireTask?.cancel()
        current.frameTask?.cancel()
        current.readyTask?.cancel()
        current.live.close(nil)
    }
}
