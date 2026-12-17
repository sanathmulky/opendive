import AppKit
import DiveKit
import SwiftUI

private typealias ViewState = SwiftUI.State

/// Native macOS Settings window (⌘,) controlling model, predictive engine, cursor speed, voice & safety.
@MainActor final class SettingsWindowController: NSObject, NSWindowDelegate {
    var onSettingsChanged: (() -> Void)?
    var onOpenPermissions: (() -> Void)?

    private var window: NSWindow?
    private let model = SettingsModel()

    func show(tab: SettingsTab = .general) {
        model.refresh()
        model.selectedTab = tab
        model.onChange = { [weak self] in self?.onSettingsChanged?() }
        model.onOpenPermissions = { [weak self] in
            self?.window?.close()
            self?.onOpenPermissions?()
        }

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = SettingsRootView(model: model)
        let hosting = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: hosting)
        w.title = "OpenDive Settings"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.titlebarAppearsTransparent = false
        w.setContentSize(NSSize(width: 560, height: 500))
        w.center()
        w.isReleasedWhenClosed = false
        w.delegate = self
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refreshPermissions()
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case speed = "Speed & Predictive"
    case voice = "Voice"
    case control = "Control & Safety"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "sparkles"
        case .speed: return "bolt.fill"
        case .voice: return "waveform"
        case .control: return "shield.lefthalf.filled"
        }
    }
}

@MainActor final class SettingsModel: ObservableObject {
    var onChange: (() -> Void)?
    var onOpenPermissions: (() -> Void)?

    @Published var selectedTab: SettingsTab = .general

    // General & Model
    @Published var apiKeyStatus: String = Credentials.keySourceDescription()
    @Published var hasKeychainKey: Bool = Credentials.hasSavedKeychainKey
    @Published var keyDraft: String = ""
    @Published var keyFeedback: String = ""
    @Published var keyFeedbackError: Bool = false
    @Published var testingKey: Bool = false

    @Published var modelID: String = PerformanceConfig.model {
        didSet { PerformanceConfig.model = modelID; onChange?() }
    }
    @Published var mediaResolution: String = PerformanceConfig.mediaResolution {
        didSet { PerformanceConfig.mediaResolution = mediaResolution; onChange?() }
    }
    @Published var thinkingLevel: String = PerformanceConfig.thinkingLevel {
        didSet { PerformanceConfig.thinkingLevel = thinkingLevel; onChange?() }
    }
    @Published var maxSteps: Int = PerformanceConfig.maxSteps {
        didSet { PerformanceConfig.maxSteps = maxSteps; onChange?() }
    }

    // Speed & Predictive
    @Published var cursorSpeed: CursorSpeedProfile = PerformanceConfig.cursorSpeed {
        didSet { PerformanceConfig.cursorSpeed = cursorSpeed; onChange?() }
    }
    @Published var predictivePrewarm: Bool = PerformanceConfig.predictivePrewarm {
        didSet { PerformanceConfig.predictivePrewarm = predictivePrewarm; onChange?() }
    }
    @Published var instantLocalCommands: Bool = PerformanceConfig.instantLocalCommands {
        didSet { PerformanceConfig.instantLocalCommands = instantLocalCommands; onChange?() }
    }
    @Published var fastTargetCheck: Bool = PerformanceConfig.fastTargetCheck {
        didSet { PerformanceConfig.fastTargetCheck = fastTargetCheck; onChange?() }
    }
    @Published var axButtonHints: Bool = PerformanceConfig.axButtonHints {
        didSet { PerformanceConfig.axButtonHints = axButtonHints; onChange?() }
    }
    @Published var settleSeconds: Double = PerformanceConfig.settleSeconds {
        didSet { PerformanceConfig.settleSeconds = settleSeconds; onChange?() }
    }
    @Published var captureMaxWidth: Int = PerformanceConfig.captureMaxWidth {
        didSet { PerformanceConfig.captureMaxWidth = captureMaxWidth; onChange?() }
    }
    @Published var jpegQuality: Double = PerformanceConfig.jpegQuality {
        didSet { PerformanceConfig.jpegQuality = jpegQuality; onChange?() }
    }

    // Voice
    @Published var voiceReplies: Bool = PerformanceConfig.voiceReplies {
        didSet { PerformanceConfig.voiceReplies = voiceReplies; onChange?() }
    }
    @Published var silenceMs: Double = Double(PerformanceConfig.silenceMs) {
        didSet { PerformanceConfig.silenceMs = Int(silenceMs.rounded()); onChange?() }
    }
    @Published var proactiveSpeechCapture: Bool = PerformanceConfig.proactiveSpeechCapture {
        didSet { PerformanceConfig.proactiveSpeechCapture = proactiveSpeechCapture; onChange?() }
    }
    @Published var voiceProcessing: Bool = PerformanceConfig.voiceProcessing {
        didSet { PerformanceConfig.voiceProcessing = voiceProcessing; onChange?() }
    }

    // Control & Safety
    @Published var systemCursorTakeover: Bool = PerformanceConfig.systemCursorTakeover {
        didSet { PerformanceConfig.systemCursorTakeover = systemCursorTakeover; onChange?() }
    }
    @Published var pinSessionPanel: Bool = PerformanceConfig.pinSessionPanel {
        didSet { PerformanceConfig.pinSessionPanel = pinSessionPanel; onChange?() }
    }
    @Published var shareStartingAppOnly: Bool = PerformanceConfig.shareStartingAppOnly {
        didSet { PerformanceConfig.shareStartingAppOnly = shareStartingAppOnly; onChange?() }
    }
    @Published var shareStartingDisplayOnly: Bool = PerformanceConfig.shareStartingDisplayOnly {
        didSet { PerformanceConfig.shareStartingDisplayOnly = shareStartingDisplayOnly; onChange?() }
    }

    // Permissions
    @Published var hasAccessibility: Bool = AXIsProcessTrusted()
    @Published var hasScreenRecording: Bool = CGPreflightScreenCaptureAccess()
    @Published var micStatus: String = VoiceIO.permission

    // Live Telemetry & Local Benchmark
    @Published var telemetry: LatencySnapshot = LatencyTracker.shared.snapshot
    @Published var runningBenchmark: Bool = false
    @Published var benchmarkSummary: String = ""

    func refresh() {
        apiKeyStatus = Credentials.keySourceDescription()
        hasKeychainKey = Credentials.hasSavedKeychainKey
        modelID = PerformanceConfig.model
        mediaResolution = PerformanceConfig.mediaResolution
        thinkingLevel = PerformanceConfig.thinkingLevel
        maxSteps = PerformanceConfig.maxSteps
        cursorSpeed = PerformanceConfig.cursorSpeed
        predictivePrewarm = PerformanceConfig.predictivePrewarm
        instantLocalCommands = PerformanceConfig.instantLocalCommands
        fastTargetCheck = PerformanceConfig.fastTargetCheck
        axButtonHints = PerformanceConfig.axButtonHints
        settleSeconds = PerformanceConfig.settleSeconds
        captureMaxWidth = PerformanceConfig.captureMaxWidth
        jpegQuality = PerformanceConfig.jpegQuality
        voiceReplies = PerformanceConfig.voiceReplies
        silenceMs = Double(PerformanceConfig.silenceMs)
        proactiveSpeechCapture = PerformanceConfig.proactiveSpeechCapture
        voiceProcessing = PerformanceConfig.voiceProcessing
        systemCursorTakeover = PerformanceConfig.systemCursorTakeover
        pinSessionPanel = PerformanceConfig.pinSessionPanel
        shareStartingAppOnly = PerformanceConfig.shareStartingAppOnly
        shareStartingDisplayOnly = PerformanceConfig.shareStartingDisplayOnly
        telemetry = LatencyTracker.shared.snapshot
        LatencyTracker.shared.onUpdate = { [weak self] snap in self?.telemetry = snap }
        refreshPermissions()
    }

    func runLocalBenchmark() {
        guard !runningBenchmark else { return }
        runningBenchmark = true
        benchmarkSummary = "Running local benchmark…"
        Task {
            let r = await LatencyTracker.runLocalBenchmark()
            var parts = [
                String(format: "%dx%d (%d KB)", r.width, r.height, r.jpegKB),
                String(format: "JPEG %.1f ms", r.jpegEncodeMs),
                String(format: "Diff %.2f ms", r.frameDiffMs),
                String(format: "Packet %.2f ms", r.packetMs),
            ]
            if let cold = r.captureMs, let cached = r.cachedCaptureMs {
                parts.append(String(format: "Capture %.0f ms (cached %.0f ms)", cold, cached))
            }
            benchmarkSummary = parts.joined(separator: " · ")
            runningBenchmark = false
        }
    }

    func clearTelemetry() {
        LatencyTracker.shared.reset()
        telemetry = LatencyTracker.shared.snapshot
    }

    func refreshPermissions() {
        hasAccessibility = AXIsProcessTrusted()
        hasScreenRecording = CGPreflightScreenCaptureAccess()
        micStatus = VoiceIO.permission
    }

    func saveKey() {
        do {
            try Credentials.saveKey(keyDraft)
            keyDraft = ""
            apiKeyStatus = Credentials.keySourceDescription()
            hasKeychainKey = Credentials.hasSavedKeychainKey
            keyFeedbackError = false
            keyFeedback = "Saved to macOS Keychain."
            onChange?()
        } catch {
            keyFeedbackError = true
            keyFeedback = error.localizedDescription
        }
    }

    func removeKey() {
        do {
            try Credentials.saveKey(nil)
            apiKeyStatus = Credentials.keySourceDescription()
            hasKeychainKey = Credentials.hasSavedKeychainKey
            keyFeedbackError = false
            keyFeedback = "Removed from Keychain."
            onChange?()
        } catch {
            keyFeedbackError = true
            keyFeedback = error.localizedDescription
        }
    }

    func testKey() {
        guard !testingKey else { return }
        testingKey = true
        keyFeedback = "Testing connection…"
        keyFeedbackError = false
        let currentModel = modelID
        Task {
            let result = await Credentials.testKey(model: currentModel)
            testingKey = false
            keyFeedbackError = !result.ok
            keyFeedback = result.message
        }
    }

    func resetFastDefaults() {
        PerformanceConfig.resetToFastDefaults()
        refresh()
        onChange?()
    }
}

private struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            // Top segmented tab bar
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        model.selectedTab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon).font(.system(size: 12, weight: .semibold))
                            Text(tab.rawValue).font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(model.selectedTab == tab ? Color.accentColor.opacity(0.16) : Color.clear)
                        )
                        .foregroundStyle(model.selectedTab == tab ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch model.selectedTab {
                    case .general: GeneralSettingsPane(model: model)
                    case .speed: SpeedSettingsPane(model: model)
                    case .voice: VoiceSettingsPane(model: model)
                    case .control: ControlSettingsPane(model: model)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            HStack {
                Button("Reset Fast Defaults") { model.resetFastDefaults() }
                    .controlSize(.small)
                Spacer()
                Text("Shortcuts: ⌥⌘Space composer · ⌘, settings · Esc×2 stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 560, height: 500)
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsCard(title: "Gemini API Key") {
            HStack {
                Label(model.apiKeyStatus, systemImage: model.apiKeyStatus == "Not configured" ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                    .foregroundStyle(model.apiKeyStatus == "Not configured" ? Color.orange : Color.green)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button(model.testingKey ? "Testing…" : "Test Key") { model.testKey() }
                    .disabled(model.testingKey)
                    .controlSize(.small)
                if model.hasKeychainKey {
                    Button("Remove", role: .destructive) { model.removeKey() }
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                SecureField("Paste new Gemini API key (stored in Keychain)", text: $model.keyDraft)
                    .textFieldStyle(.roundedBorder)
                Button("Save") { model.saveKey() }
                    .disabled(model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !model.keyFeedback.isEmpty {
                Text(model.keyFeedback)
                    .font(.caption)
                    .foregroundStyle(model.keyFeedbackError ? Color.red : Color.secondary)
            }
        }

        SettingsCard(title: "Model & Inference") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Gemini Live Model").frame(width: 150, alignment: .leading)
                    Picker("", selection: $model.modelID) {
                        ForEach(PerformanceConfig.availableModels, id: \.self) { id in
                            Text(id).tag(id)
                        }
                    }
                    .labelsHidden()
                }

                HStack {
                    Text("Media Resolution").frame(width: 150, alignment: .leading)
                    Picker("", selection: $model.mediaResolution) {
                        Text("Low (Fastest)").tag("LOW")
                        Text("Medium (Balanced)").tag("MEDIUM")
                        Text("High (Sharpest)").tag("HIGH")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack {
                    Text("Thinking Level").frame(width: 150, alignment: .leading)
                    Picker("", selection: $model.thinkingLevel) {
                        Text("Auto (Fastest Live)").tag("AUTO")
                        Text("Low").tag("LOW")
                        Text("Medium").tag("MEDIUM")
                        Text("High").tag("HIGH")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack {
                    Text("Max Steps per Task").frame(width: 150, alignment: .leading)
                    Stepper(value: $model.maxSteps, in: 10...120, step: 10) {
                        Text("\(model.maxSteps) steps")
                    }
                }
            }
        }
    }
}

private struct SpeedSettingsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsCard(title: "Cursor & Action Speed") {
            Picker("Profile", selection: $model.cursorSpeed) {
                ForEach(CursorSpeedProfile.allCases, id: \.self) { p in
                    Text(p.title).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(model.cursorSpeed.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        SettingsCard(title: "Predictive Execution") {
            Toggle(isOn: $model.predictivePrewarm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Predictive Session Pre-Warm")
                    Text("Pre-connects Gemini Live and pre-captures your screen as soon as you open the composer.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.instantLocalCommands) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instant Local Commands (<50 ms)")
                    Text("Runs safe scroll, tab, zoom, copy/paste, and app-launch commands locally without waiting on the API.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.fastTargetCheck) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fast Target Verification")
                    Text("Skips redundant pre-click screenshot when the frame is <1.2 s fresh (always verifies risky/confirmed clicks).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.axButtonHints) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility Button Coordinates")
                    Text("Sends exact macOS button centers on every frame so Gemini clicks accurately on the first try.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        SettingsCard(title: "Capture & Settle Timing") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Post-Action Settle").frame(width: 140, alignment: .leading)
                    Slider(value: $model.settleSeconds, in: 0.15...1.5, step: 0.05)
                    Text(String(format: "%.2f s", model.settleSeconds)).monospacedDigit().frame(width: 48, alignment: .trailing)
                }

                HStack {
                    Text("Capture Max Width").frame(width: 140, alignment: .leading)
                    Picker("", selection: $model.captureMaxWidth) {
                        Text("1024 px (Fastest)").tag(1024)
                        Text("1280 px (Balanced)").tag(1280)
                        Text("1440 px (Sharpest)").tag(1440)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                HStack {
                    Text("JPEG Quality").frame(width: 140, alignment: .leading)
                    Slider(value: $model.jpegQuality, in: 0.45...0.90, step: 0.05)
                    Text("\(Int((model.jpegQuality * 100).rounded()))%").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
            }
        }

        SettingsCard(title: "Live Telemetry & Diagnostics") {
            let t = model.telemetry
            HStack(spacing: 14) {
                MetricBadge(label: "Last Mode", value: t.lastMode)
                MetricBadge(label: "Connect", value: t.connectMs.map { "\($0) ms" } ?? "—")
                MetricBadge(label: "Capture", value: t.captureMs.map { "\($0) ms" } ?? "—")
                MetricBadge(label: "1st Action", value: t.firstToolCallMs.map { "\($0) ms" } ?? "—")
                MetricBadge(label: "Settle", value: t.settleMs.map { "\($0) ms" } ?? "—")
            }
            HStack {
                Text("Runs: \(t.totalRuns) · Pre-warm hits: \(t.prewarmHits) · Instant local: \(t.instantRuns)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(model.runningBenchmark ? "Benchmarking…" : "Run Speed Benchmark") { model.runLocalBenchmark() }
                    .disabled(model.runningBenchmark)
                    .controlSize(.small)
                if t.totalRuns > 0 {
                    Button("Clear") { model.clearTelemetry() }.controlSize(.small)
                }
            }
            if !model.benchmarkSummary.isEmpty {
                Text(model.benchmarkSummary)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct VoiceSettingsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsCard(title: "Voice Conversation") {
            Toggle(isOn: $model.voiceReplies) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spoken Voice Replies")
                    Text("Play Gemini's 24 kHz audio replies aloud (off = captions only, zero echo gating).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.proactiveSpeechCapture) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Proactive Speech-Start Capture")
                    Text("Captures and streams a fresh screenshot the moment you start speaking.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.voiceProcessing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hardware Echo Cancellation")
                    Text("Enable macOS Voice Processing IO even when spoken replies are off.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        SettingsCard(title: "End-of-Speech Latency") {
            HStack {
                Text("Silence Trigger").frame(width: 130, alignment: .leading)
                Slider(value: $model.silenceMs, in: 150...600, step: 10)
                Text("\(Int(model.silenceMs.rounded())) ms").monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            Text("Lower values make Gemini respond faster after you stop talking; raise slightly if you pause mid-sentence.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ControlSettingsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        SettingsCard(title: "Pointer & Scope") {
            Toggle(isOn: $model.systemCursorTakeover) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("System Cursor Takeover")
                    Text("Move the real macOS cursor instead of the separate blue virtual pointer (needed for apps that ignore virtual events).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $model.pinSessionPanel) {
                Text("Pin Session Panel in place")
            }
            .disabled(!model.systemCursorTakeover)

            Toggle(isOn: $model.shareStartingAppOnly) {
                Text("Share Starting App Only")
            }

            Toggle(isOn: $model.shareStartingDisplayOnly) {
                Text("Share Starting Display Only")
            }
        }

        SettingsCard(title: "macOS Permissions") {
            PermissionRow(name: "Accessibility (Clicks & Typing)", granted: model.hasAccessibility) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            PermissionRow(name: "Screen Recording (Capture)", granted: model.hasScreenRecording) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            PermissionRow(name: "Microphone (Voice Mode)", granted: model.micStatus == "authorized") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            }

            HStack {
                Button("Refresh Status") { model.refreshPermissions() }.controlSize(.small)
                Button("Open Setup Guide…") { model.onOpenPermissions?() }.controlSize(.small)
            }
            .padding(.top, 4)
        }
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            )
        }
    }
}

private struct MetricBadge: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PermissionRow: View {
    let name: String
    let granted: Bool
    let openSettings: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? Color.green : Color.orange)
            Text(name)
            Spacer()
            if !granted {
                Button("Open Settings", action: openSettings).controlSize(.small)
            } else {
                Text("Allowed").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
