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
        let nonAppWords: Set<String> = [
            "a", "an", "the", "my", "this", "that", "it", "link", "tab", "window", "file",
            "folder", "page", "site", "website", "email", "message", "video", "doc", "document",
            "button", "menu", "first", "second", "third", "last", "next", "previous", "new",
        ]
        for prefix in ["open ", "launch ", "switch to "] where lower.hasPrefix(prefix) {
            let appName = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
            let words = appName.split(separator: " ").map { $0.lowercased() }
            guard !appName.isEmpty, words.count <= 3,
                  !appName.contains("."), !appName.contains("/"), !appName.contains(":"),
                  !words.contains(where: { nonAppWords.contains($0) }) else {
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

/// Context-aware predictive text completion for the Composer.
/// Ranks recent personal history, frontmost-app suggestions, and instant local commands.
public enum IntentPredictor {
    private static let builtInInstant = [
        "scroll down", "scroll up", "scroll down a lot", "scroll up a lot",
        "scroll to top", "scroll to bottom", "page down", "page up",
        "next tab", "previous tab", "new tab", "reopen tab",
        "go back", "go forward", "reload page",
        "zoom in", "zoom out", "reset zoom",
        "copy", "paste", "undo", "redo", "select all",
        "switch app", "next window", "minimize window",
        "open Safari", "open Chrome", "open Finder", "open Terminal", "open Notes", "open Mail",
    ]

    private static let appContextual: [String: [String]] = [
        "com.apple.Safari": ["new tab", "next tab", "previous tab", "go back", "reload page", "scroll down"],
        "com.google.Chrome": ["new tab", "next tab", "previous tab", "go back", "reload page", "scroll down"],
        "company.thebrowser.Browser": ["new tab", "next tab", "previous tab", "go back", "reload page", "scroll down"],
        "com.brave.Browser": ["new tab", "next tab", "previous tab", "go back", "reload page", "scroll down"],
        "com.apple.finder": ["go back", "open Downloads", "select all", "scroll down"],
        "com.apple.Terminal": ["scroll down", "scroll up", "copy", "paste", "new tab"],
        "com.microsoft.VSCode": ["next tab", "previous tab", "zoom in", "zoom out", "scroll down"],
        "com.todesktop.230313mzl4w4u92": ["next tab", "previous tab", "scroll down", "copy", "paste"],
    ]

    /// Returns the full predicted string matching `prefix` (case-insensitive), or `nil`.
    public static func suggest(for prefix: String, history: [String], frontBundleID: String? = nil) -> String? {
        let trimmed = prefix.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        let lower = trimmed.lowercased()

        // 1. Personal history (most recent first)
        for item in history.reversed() {
            if item.lowercased().hasPrefix(lower), item.count > trimmed.count {
                return item
            }
        }
        // 2. Frontmost-app contextual actions
        if let bundle = frontBundleID, let items = appContextual[bundle] {
            for item in items where item.lowercased().hasPrefix(lower) && item.count > trimmed.count {
                return item
            }
        }
        // 3. Built-in instant local commands
        for item in builtInInstant where item.lowercased().hasPrefix(lower) && item.count > trimmed.count {
            return item
        }
        return nil
    }
}

/// Pre-connects a warm Gemini Live WebSocket and keeps a fresh pre-captured display frame
/// while the user opens the composer or types, eliminating cold-start latency on submit.
@MainActor final class SessionWarmer {
    struct WarmSlot {
        let model: String
        let mediaResolution: String
        let thinkingLevel: String
        let live: GeminiLive
        let createdAt: TimeInterval
        var frame: Frame?
        var frameTask: Task<Void, Never>?
        var freshenTask: Task<Void, Never>?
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
        let level = PerformanceConfig.thinkingLevel

        // Reuse existing warm socket if still fresh and matching settings; refresh frame if stale.
        if var existing = slot,
           existing.model == model,
           existing.mediaResolution == resolution,
           existing.thinkingLevel == level,
           now - existing.createdAt < ttlSeconds - 5,
           !existing.live.isClosed {
            if existing.frame.map({ now - $0.capturedAt > 1.4 }) ?? true {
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
            thinkingLevel: level,
            live: live,
            createdAt: now
        )

        // Pre-capture & pre-encode JPEG immediately, then keep it fresh every 1.5 s while open.
        refreshFrame(for: &fresh)
        fresh.freshenTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self, self.slot != nil else { return }
                await self.freshenIfChanged()
            }
        }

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

    private func freshenIfChanged() async {
        guard let current = slot else { return }
        let display = ScreenCapture.displayUnderPointer()
        guard let next = try? await ScreenCapture.capture(display: display) else { return }
        guard !Task.isCancelled, let still = slot, still.createdAt == current.createdAt else { return }
        if let prev = still.frame,
           prev.displayID == next.displayID,
           prev.frontPID == next.frontPID,
           let delta = FrameDiff.change(prev, next, region: CGRect(x: 0, y: 0, width: 1000, height: 1000)),
           delta < 0.8 {
            // Pixels unchanged: keep already-encoded JPEG, just avoid wasteful re-encode.
            return
        }
        await next.prepareJPEG()
        guard !Task.isCancelled else { return }
        storeFrame(next)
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
        current.freshenTask?.cancel()
        let now = ProcessInfo.processInfo.systemUptime
        guard current.model == model,
              current.mediaResolution == PerformanceConfig.mediaResolution,
              current.thinkingLevel == PerformanceConfig.thinkingLevel,
              now - current.createdAt < ttlSeconds,
              !current.live.isClosed else {
            current.live.close(nil)
            return nil
        }
        let usableFrame: Frame?
        if let f = current.frame,
           now - f.capturedAt < 3.0,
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
        current.freshenTask?.cancel()
        current.live.close(nil)
    }
}
