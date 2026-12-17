import AppKit
import CoreGraphics
import DiveKit
import Foundation

// CLT-compatible automated unit test & live validation runner for OpenDive (no XCTest/Xcode required).
// Usage:
//   swift run -c release dive-verify --unit
//   swift run -c release dive-verify --live
//   swift run -c release dive-verify --all

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ name: String, detail: String = "") {
    if condition {
        passed += 1
        print("  [PASS] \(name)")
    } else {
        failed += 1
        print("  [FAIL] \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

private func runUnitSuite() {
    print("=== OpenDive Unit & Safety Regression Suite ===")

    // 1. PredictiveCommands: safe matches
    let safeCases: [(String, String)] = [
        ("scroll down", "scroll "),
        ("scroll up a lot", "scroll -"),
        ("scroll down 4", "scroll "),
        ("page down", "press pagedown"),
        ("next tab", "press ctrl+tab"),
        ("previous tab", "press ctrl+shift+tab"),
        ("new tab", "press cmd+t"),
        ("go back", "press cmd+["),
        ("reload page", "press cmd+r"),
        ("zoom in", "press cmd+="),
        ("reset zoom", "press cmd+0"),
        ("copy", "press cmd+c"),
        ("paste", "press cmd+v"),
        ("undo", "press cmd+z"),
        ("open Safari", "open Safari"),
        ("switch to Terminal", "open Terminal"),
    ]
    var allSafeOK = true
    for (phrase, expectedPrefix) in safeCases {
        guard let m = PredictiveCommands.match(phrase),
              let first = m.lines.first,
              first.hasPrefix(expectedPrefix) else {
            allSafeOK = false
            print("    mismatch for '\(phrase)'")
            break
        }
    }
    check(allSafeOK, "PredictiveCommands matches all \(safeCases.count) safe instant commands")

    // 2. PredictiveCommands: unsafe / multi-step rejections
    let rejectCases = [
        "open Safari and search for cats",
        "scroll down then click submit",
        "close tab",
        "quit Safari",
        "delete selected file",
        "send this email",
        "open https://example.com",
        "open example.com",
        "open the link",
        "open the first video",
        "open this email",
        "type hello world",
        "click the buy button",
        "what is on my screen?",
    ]
    var allRejectOK = true
    for phrase in rejectCases {
        if PredictiveCommands.match(phrase) != nil {
            allRejectOK = false
            print("    unexpected match for risky/complex phrase: '\(phrase)'")
        }
    }
    check(allRejectOK, "PredictiveCommands rejects all \(rejectCases.count) risky/multi-step phrases")

    // 3. IntentPredictor
    let hist = ["open Notion", "scroll down to comments", "open Chrome"]
    check(
        IntentPredictor.suggest(for: "open N", history: hist) == "open Notion",
        "IntentPredictor prioritizes personal history over defaults"
    )
    check(
        IntentPredictor.suggest(for: "ne", history: [], frontBundleID: "com.apple.Safari") == "new tab",
        "IntentPredictor provides frontmost-app contextual suggestions"
    )
    check(
        IntentPredictor.suggest(for: "s", history: hist) == nil,
        "IntentPredictor stays silent on single-character prefixes"
    )

    // 4. CursorSpeedProfile & InputDriver speed curves
    let d1000 = 1000.0
    let durInstant = CursorSpeedProfile.instant.motionRate == nil ? 0.0 : 1.0
    let durTurbo = InputDriver.motionDuration(distance: d1000, rate: CursorSpeedProfile.turbo.motionRate!, maxDuration: CursorSpeedProfile.turbo.maxMotionDuration)
    let durSnappy = InputDriver.motionDuration(distance: d1000, rate: CursorSpeedProfile.snappy.motionRate!, maxDuration: CursorSpeedProfile.snappy.maxMotionDuration)
    let durBalanced = InputDriver.motionDuration(distance: d1000, rate: CursorSpeedProfile.balanced.motionRate!, maxDuration: CursorSpeedProfile.balanced.maxMotionDuration)
    check(durInstant == 0.0, "Instant cursor profile has 0 ms travel")
    check(durTurbo <= 0.16 && durTurbo < durSnappy && durSnappy < durBalanced,
          "Cursor travel durations strictly ordered (Turbo \(Int(durTurbo * 1000))ms < Snappy \(Int(durSnappy * 1000))ms < Balanced \(Int(durBalanced * 1000))ms)")
    check(
        CursorSpeedProfile.instant.hoverSettleNs < CursorSpeedProfile.turbo.hoverSettleNs &&
        CursorSpeedProfile.turbo.hoverSettleNs < CursorSpeedProfile.snappy.hoverSettleNs &&
        CursorSpeedProfile.snappy.hoverSettleNs < CursorSpeedProfile.balanced.hoverSettleNs,
        "Hover settle timings strictly ordered across profiles"
    )

    // 5. CommandParser & safety invariants
    var parserOK = true
    for line in ["click 500,300", "doubleclick 120,240", "move 400,400 fast", "drag 10,10 90,90",
                 "scroll 500,500 down 4", "press cmd+l", "confirm 15000 500,500 Send email", "done All set"] {
        guard case .success = CommandParser.parse(line) else {
            parserOK = false
            print("    failed to parse: \(line)")
            break
        }
    }
    check(parserOK, "CommandParser parses core click/move/drag/scroll/press/confirm/done lines")

    // 6. GeminiLive.framePacket wire integrity
    var emptyThrew = false
    do { _ = try GeminiLive.framePacket(Data(), text: "test", turnComplete: true) }
    catch { emptyThrew = true }
    check(emptyThrew, "GeminiLive.framePacket rejects empty JPEG")

    let sampleJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
    var packetOK = false
    if let pkt = try? GeminiLive.framePacket(sampleJPEG, text: "obs \"quoted\"\nline2", turnComplete: true),
       let obj = try? JSONSerialization.jsonObject(with: pkt) as? [String: Any],
       let cc = obj["clientContent"] as? [String: Any],
       cc["turnComplete"] as? Bool == true {
        packetOK = true
    }
    check(packetOK, "GeminiLive.framePacket emits valid JSON with base64 inlineData and escaped text")

    // 7. PerformanceConfig persistence & reset (save and restore current user prefs)
    let savedSpeed = PerformanceConfig.cursorSpeed
    let savedSettle = PerformanceConfig.settleSeconds
    PerformanceConfig.cursorSpeed = .instant
    PerformanceConfig.settleSeconds = 0.25
    check(
        PerformanceConfig.cursorSpeed == .instant && abs(PerformanceConfig.settleSeconds - 0.25) < 0.001,
        "PerformanceConfig persists custom speed and settle values"
    )
    PerformanceConfig.cursorSpeed = savedSpeed
    PerformanceConfig.settleSeconds = savedSettle
}

@MainActor
private func runLiveValidation() async {
    print("\n=== OpenDive Live Hardware & Gemini 4 Live Validation ===")

    // 1. Local image/capture benchmark at 1024, 1280, 1440
    let origWidth = PerformanceConfig.captureMaxWidth
    defer { PerformanceConfig.captureMaxWidth = origWidth }
    for w in [1024, 1280, 1440] {
        PerformanceConfig.captureMaxWidth = w
        let r = await LatencyTracker.runLocalBenchmark()
        let capStr: String
        if let cold = r.captureMs, let cached = r.cachedCaptureMs {
            capStr = String(format: "capture=%.1fms cached=%.1fms", cold, cached)
        } else {
            capStr = "capture=skipped(no TCC in terminal)"
        }
        print(String(format: "  [BENCH %4dpx] jpeg=%3dKB encode=%.1fms diff=%.2fms packet=%.2fms %@",
                     w, r.jpegKB, r.jpegEncodeMs, r.frameDiffMs, r.packetMs, capStr))
        check(r.jpegEncodeMs < 80 && r.frameDiffMs < 15 && r.packetMs < 10,
              "Local pipeline within budget at \(w)px")
    }

    // 2. Cursor speed comparison table
    print("  [CURSOR CURVES] distance -> Balanced(old) | Turbo(new) | Instant")
    for d in [200.0, 600.0, 1200.0] {
        let oldMs = InputDriver.motionDuration(distance: d, rate: 2400, maxDuration: 1.2) * 1000
        let turboMs = InputDriver.motionDuration(distance: d, rate: CursorSpeedProfile.turbo.motionRate!, maxDuration: CursorSpeedProfile.turbo.maxMotionDuration) * 1000
        print(String(format: "    %4.0f px -> %5.0f ms | %4.0f ms | 0 ms (%.1fx faster)", d, oldMs, turboMs, oldMs / max(1, turboMs)))
    }

    // 3. Keychain + Gemini 4 Live API test (never prints the key!)
    let keySource = Credentials.keySourceDescription()
    print("  [KEY] source=\(keySource)")
    let ping = await Credentials.testKey(model: PerformanceConfig.model)
    check(ping.ok, "Gemini API key validation (\(ping.message))")
    guard ping.ok, let key = Credentials.geminiKey() else { return }

    // 4. Cold WebSocket connect vs Pre-Warmed WebSocket connect + live turn
    func waitForReady(_ live: GeminiLive) async -> (ok: Bool, ms: Int, reason: String) {
        let t0 = ProcessInfo.processInfo.systemUptime
        for await ev in live.events {
            let ms = Int((ProcessInfo.processInfo.systemUptime - t0) * 1000)
            switch ev {
            case .ready: return (true, ms, "ready")
            case .closed(let r): return (false, ms, r)
            default: continue
            }
        }
        return (false, Int((ProcessInfo.processInfo.systemUptime - t0) * 1000), "stream ended")
    }

    // Cold connect
    let coldLive = GeminiLive(apiKey: key, model: PerformanceConfig.model, system: Agent.systemPrompt())
    coldLive.connect()
    let coldRes = await waitForReady(coldLive)
    coldLive.close(nil)
    check(coldRes.ok, "Cold Gemini 4 Live WebSocket handshake (\(coldRes.ms) ms)", detail: coldRes.reason)

    // Pre-warmed connect (connect starts while user types ~1.2 s, then measure submit wait + live turn!)
    let warmLive = GeminiLive(apiKey: key, model: PerformanceConfig.model, system: Agent.systemPrompt())
    warmLive.connect()
    try? await Task.sleep(for: .milliseconds(1200))
    let submitStart = ProcessInfo.processInfo.systemUptime
    var warmReadyMs: Int?
    var firstReplyMs: Int?
    var gotToolOrText = false

    // Generate tiny valid JPEG for live test turn
    let ctx = CGContext(
        data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )!
    ctx.setFillColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    let testJPEG = ScreenCapture.encodeJPEG(ctx.makeImage()!, quality: 0.65)!

    let liveTurnTask = Task {
        for await ev in warmLive.events {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - submitStart) * 1000)
            switch ev {
            case .ready:
                warmReadyMs = elapsed
                warmLive.sendFrame(
                    testJPEG,
                    text: "Task: reply immediately with computer tool calling `done OK`.\nobservationID: TEST1234",
                    turnComplete: true
                )
            case .toolCall(_, let cmds, _):
                firstReplyMs = elapsed
                gotToolOrText = true
                print("  [LIVE TURN] toolCall received in \(elapsed) ms: \(cmds.replacingOccurrences(of: "\n", with: " | "))")
                warmLive.close(nil)
                return
            case .speech(let s):
                if firstReplyMs == nil { firstReplyMs = elapsed }
                gotToolOrText = true
                print("  [LIVE TURN] speech chunk at \(elapsed) ms: \(s.prefix(60))")
            case .turnComplete:
                warmLive.close(nil)
                return
            case .closed(let reason):
                print("  [LIVE TURN] closed: \(reason)")
                return
            default:
                continue
            }
        }
    }

    // Timeout guard (15 s)
    let timeoutTask = Task {
        try? await Task.sleep(for: .seconds(15))
        warmLive.close("timeout")
    }
    await liveTurnTask.value
    timeoutTask.cancel()

    check((warmReadyMs ?? 9999) <= 50,
          "Pre-warmed submit connect wait = \(warmReadyMs ?? -1) ms (vs cold \(coldRes.ms) ms)")
    check(gotToolOrText,
          "Live gemini-4-live turn responded in \(firstReplyMs ?? -1) ms")
}

@main
struct DiveVerifyMain {
    static func main() async {
        let args = Set(CommandLine.arguments.dropFirst())
        let runAll = args.isEmpty || args.contains("--all")
        if runAll || args.contains("--unit") {
            runUnitSuite()
        }
        if runAll || args.contains("--live") {
            await runLiveValidation()
        }
        print("\n=== SUMMARY: \(passed) passed, \(failed) failed ===")
        exit(failed == 0 ? 0 : 1)
    }
}
