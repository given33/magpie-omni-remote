@preconcurrency import AVFoundation
@preconcurrency import Speech
import SwiftUI


struct OmniVoiceEditor: View {
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var speech = LocalDictation()
    @AppStorage("dsh.voice.locale") private var locale = ""
    @State private var level: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Picker("识别语言", selection: $locale) {
                    Text("跟随系统首选语言").tag("")
                    ForEach(LocalDictation.availableLocales, id: \.identifier) { language in
                        Text(Locale.current.localizedString(forIdentifier: language.identifier) ?? language.identifier)
                            .tag(language.identifier)
                    }
                }
                .disabled(speech.active || speech.requesting)

                Section {
                    TextEditor(text: $speech.text)
                        .frame(minHeight: 160)
                        .disabled(speech.active)
                } header: {
                    HStack {
                        Text("转写预览")
                        Spacer()
                        if !speech.text.isEmpty && !speech.active {
                            Button("清空") { speech.text = "" }
                                .font(.caption)
                        }
                    }
                }

                if let problem = speech.problem {
                    Text(problem)
                        .foregroundStyle(MagpieTheme.amber)
                }
                if speech.requesting {
                    ProgressView("正在请求语音权限…")
                }

                Button {
                    if speech.active { speech.stop() }
                    else { Task { await speech.start(locale: locale) } }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: speech.active ? "stop.circle.fill" : "mic.fill")
                            .foregroundStyle(speech.active ? MagpieTheme.red : MagpieTheme.accent)
                        Text(speech.active ? "停止录音" : (speech.text.isEmpty ? "开始录音" : "继续追加录音"))
                        Spacer(minLength: 0)
                        if speech.active { OmniVoiceLevelMeter(level: level) }
                    }
                }
                .disabled(speech.requesting)
            }
            .navigationTitle("语音输入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        speech.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("插入草稿") {
                        let value = speech.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        speech.cancel()
                        if !value.isEmpty { insert(value) }
                        dismiss()
                    }
                    .disabled(speech.active || speech.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onDisappear { speech.event = nil; speech.cancel() }
            .onAppear {
                speech.event = { kind, _, amount in
                    switch kind {
                    case "level": level = amount ?? 0
                    case "recording": level = 0; MagpieHaptics.light()
                    default: break
                    }
                }
            }
            .onChange(of: scene) { _, state in
                if state == .background { speech.cancel() }
            }
        }
    }
}

final class OmniVoiceLevelSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak = 0.0
    private var smoothed = 0.0
    private var lastEmission = -Double.infinity

    func sample(_ level: Double, at time: TimeInterval) -> Double? {
        lock.withLock {
            peak = max(peak, min(1, level))
            guard time - lastEmission >= 1.0 / 30 else { return nil }
            lastEmission = time
            smoothed += (peak - smoothed) * (peak > smoothed ? 0.75 : 0.35)
            peak = 0
            return smoothed
        }
    }
}

@MainActor final class LocalDictation: ObservableObject {
    @Published var text = ""
    @Published var problem: String?
    @Published var active = false
    @Published var requesting = false
    /// 事件回调（level / recording / permission-ready / final / error）只在主线程触发，
    /// 因此回调本身也隔离在主 actor，回调里可以直接使用触觉与界面状态。
    @MainActor var event: (@MainActor (String, String?, Double?) -> Void)?
    static let availableLocales = SFSpeechRecognizer.supportedLocales().sorted { $0.identifier < $1.identifier }

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var tap = false
    private var audioActive = false
    private var generation = UUID()
    private var deadline: Task<Void, Never>?
    private var settle: Task<Void, Never>?

    private func deviceRecognizer(_ locale: String) -> SFSpeechRecognizer? {
        let preferences = locale.isEmpty ? Locale.preferredLanguages + [Locale.current.identifier] : [locale]
        for id in preferences {
            let candidate = Locale(identifier: id)
            // Prefer the exact region, then a supported dialect of the same language/script.
            let matches = Self.availableLocales.filter {
                $0.language.languageCode == candidate.language.languageCode &&
                    (candidate.language.script == nil || $0.language.script == candidate.language.script)
            }
            for language in [candidate] + matches {
                if let engine = SFSpeechRecognizer(locale: language), engine.isAvailable, engine.supportsOnDeviceRecognition {
                    return engine
                }
            }
        }
        return nil
    }

    private func fail(_ message: String) {
        problem = message
        event?("error", message, nil)
    }

    func start(locale: String, freshGestureAfterPermissions: Bool = false) async {
        guard !active, !requesting else { return }
        cancel()
        let token = UUID()
        generation = token
        requesting = true
        problem = nil
        defer { if generation == token { requesting = false } }

        let previous = SFSpeechRecognizer.authorizationStatus()
        let audioPermission = AVAudioApplication.shared.recordPermission
        let status: SFSpeechRecognizerAuthorizationStatus = previous == .notDetermined
            ? await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            } : previous
        guard generation == token else { return }
        guard status == .authorized else {
            fail("请在 iOS 设置里允许 Magpie Omni 使用语音识别。")
            return
        }

        let microphone: Bool = audioPermission == .undetermined
            ? await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            } : audioPermission == .granted
        guard generation == token else { return }
        guard microphone else {
            fail("请在 iOS 设置里允许 Magpie Omni 使用麦克风。")
            return
        }
        if freshGestureAfterPermissions && (previous == .notDetermined || audioPermission == .undetermined) {
            event?("permission-ready", "已授权，请重新按住麦克风说话", nil)
            return
        }
        guard let recognizer = deviceRecognizer(locale) else {
            fail("当前语言的设备端识别不可用，请在语音设置中切换语言，或使用系统键盘听写。")
            return
        }

        let audio = AVAudioSession.sharedInstance()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true

        let existing = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = existing.isEmpty ? "" : existing + "\n"
        do {
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            audioActive = true
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                cancel()
                fail("当前没有可用的麦克风输入。")
                return
            }
            let sampler = OmniVoiceLevelSampler()
            input.installTap(onBus: 0, bufferSize: 512, format: format) { @Sendable [weak self] buffer, _ in
                request.append(buffer)
                guard let samples = buffer.floatChannelData?.pointee else { return }
                let frames = Int(buffer.frameLength)
                guard frames > 0 else { return }
                var energy: Float = 0
                for frame in 0..<frames {
                    let sample = samples[frame * buffer.stride]
                    energy += sample * sample
                }
                // Map mean-square power logarithmically so quiet syllables remain visible.
                let decibels = 10 * log10(max(Double(energy) / Double(frames), 1e-10))
                guard let level = sampler.sample((decibels + 58) / 48, at: ProcessInfo.processInfo.systemUptime) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, self.active else { return }
                    self.event?("level", nil, level)
                }
            }
            tap = true
            self.recognizer = recognizer
            self.request = request
            task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
                let words = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal == true
                let failed = error != nil
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    if let words, !words.isEmpty { self.text = prefix + words }
                    if isFinal || failed {
                        if failed && self.active && self.text == existing { self.fail("语音识别未完成，请重试。") }
                        else { self.event?("final", self.text, nil) }
                        self.cancel()
                    }
                }
            }
            engine.prepare()
            try engine.start()
            active = true
            event?("recording", nil, nil)
            deadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(55))
                guard !Task.isCancelled else { return }
                self?.stop()
            }
        } catch {
            cancel()
            fail(error.localizedDescription)
        }
    }

    func stop() {
        let hadAudio = active
        releaseAudio()
        if hadAudio, event != nil {
            settle?.cancel()
            settle = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1800))
                guard !Task.isCancelled, let self else { return }
                self.event?("final", self.text, nil)
                self.cancel()
            }
        }
    }

    private func releaseAudio() {
        active = false
        if engine.isRunning { engine.stop() }
        if tap {
            engine.inputNode.removeTap(onBus: 0)
            tap = false
        }
        request?.endAudio()
        request = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }

    func cancel() {
        generation = UUID()
        deadline?.cancel(); deadline = nil
        settle?.cancel(); settle = nil
        requesting = false
        releaseAudio()
        task?.cancel()
        task = nil
        recognizer = nil
    }
}

/// A short tap opens the editable transcript. During a hold only the final result
/// is appended; sliding up or leaving the foreground discards the recording.
struct OmniHeldTranscript {
    private var words: String?
    private var released = false
    private var finished = false

    mutating func final(_ text: String) -> String? {
        words = text
        return take()
    }
    mutating func release(cancelled: Bool) -> String? {
        finished = finished || cancelled
        released = true
        return take()
    }
    private mutating func take() -> String? {
        guard released, !finished, let words, !words.isEmpty else { return nil }
        finished = true
        return words
    }
}

/// 5 段原生声波指示器：按实时电平逐段点亮；开启「减弱动态效果」时保持静态刻度，不随电平抖动。
struct OmniVoiceLevelMeter: View {
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let heights: [CGFloat] = [6, 10, 14, 10, 6]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                let lit = !reduceMotion && level > Double(index + 1) / 6
                Capsule()
                    .fill(lit ? MagpieTheme.red : MagpieTheme.textMuted.opacity(0.45))
                    .frame(width: 3, height: Self.heights[index])
            }
        }
        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}

struct OmniVoiceButton: View {
    let openEditor: () -> Void
    let insert: (String) -> Void
    @StateObject private var speech = LocalDictation()
    @State private var pending: Task<Void, Never>?
    @State private var transcript = OmniHeldTranscript()
    @State private var pressed = false
    @State private var held = false
    @State private var discard = false
    @State private var level: Double = 0
    @State private var notice: String?
    @Environment(\.scenePhase) private var scene
    @AppStorage("dsh.voice.locale") private var locale = ""

    var body: some View {
        Image(systemName: discard ? "xmark" : speech.active ? "waveform" : "mic")
            .foregroundStyle(speech.active && !discard ? MagpieTheme.red : MagpieTheme.textPrimary)
            .frame(width: 44, height: 44)
            .magpieLiquidCapsule(tint: speech.active ? MagpieTheme.red : nil, interactive: true)
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                discard = drag.translation.height < -48
                guard !pressed else { return }; pressed = true; held = false
                notice = nil
                pending = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    guard pressed else { return }; held = true; transcript = OmniHeldTranscript(); speech.text = ""
                    speech.event = { kind, value, amount in
                        switch kind {
                        case "level": level = amount ?? 0
                        case "recording": level = 0; MagpieHaptics.light()
                        case "permission-ready": notice = value
                        case "error": MagpieHaptics.error()
                        case "final":
                            if let value, let words = transcript.final(value) { insert(words); MagpieHaptics.success() }
                        default: break
                        }
                    }
                    await speech.start(locale: locale, freshGestureAfterPermissions: true)
                }
            }.onEnded { drag in
                discard = drag.translation.height < -48
                pending?.cancel(); pressed = false
                if !held { openEditor() }
                else {
                    if discard { MagpieHaptics.warning() }
                    if let words = transcript.release(cancelled: discard) { insert(words) }
                    if discard || !speech.active { speech.cancel() } else { speech.stop() }
                }
            })
            .accessibilityLabel("语音输入").accessibilityAddTraits(.isButton)
            .accessibilityHint("轻点打开听写，按住录音，上滑取消。")
            .accessibilityAction { openEditor() }
            .overlay(alignment: .top) {
                VStack(spacing: 6) {
                    if let notice {
                        Text(notice)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(MagpieTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .magpieLiquidSurface(cornerRadius: 10)
                    }
                    if held && pressed || (speech.active && !discard) {
                        VStack(spacing: 6) {
                            if speech.active && !discard { OmniVoiceLevelMeter(level: level) }
                            if held && pressed {
                                Text(discard ? "松开取消" : "松开转写")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(discard ? MagpieTheme.red : MagpieTheme.textPrimary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .magpieLiquidSurface(cornerRadius: 10, tint: discard ? MagpieTheme.red : nil)
                    }
                }
                .fixedSize()
                .offset(y: -36)
            }
            .alert("语音输入", isPresented: Binding(get: { speech.problem != nil }, set: { if !$0 { speech.problem = nil } })) {
                Button("好") { speech.problem = nil }
            } message: { Text(speech.problem ?? "") }
            .onDisappear { cancel() }
            .onChange(of: scene) { _, phase in if phase != .active { cancel() } }
            .task(id: notice) {
                guard notice != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                notice = nil
            }
    }
    private func cancel() { pending?.cancel(); pressed = false; discard = true; speech.cancel() }
}

struct OmniVoiceInput: View {
    @Binding var draft: String
    @State private var editing = false
    static func append(_ transcript: String, to draft: String) -> String {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? draft : draft + (draft.isEmpty ? "" : "\n") + text
    }
    private func insert(_ text: String) { draft = Self.append(text, to: draft) }
    var body: some View {
        OmniVoiceButton(openEditor: { editing = true }, insert: insert)
            .sheet(isPresented: $editing) { OmniVoiceEditor(insert: insert) }
    }
}
