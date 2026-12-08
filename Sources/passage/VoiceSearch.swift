import AppKit
import AVFoundation
import Speech

/// Voice search (0.9.1): say what you remember and Passage searches for it. Off until turned on in Settings.
/// Passage asks macOS for the microphone and for speech recognition only the first time you press the microphone,
/// and it listens only while the button is on. Recognition runs on this Mac: if the language has no on-device model,
/// Passage refuses rather than send the audio to Apple's servers.
@MainActor
final class VoiceSearch: ObservableObject {
    static let shared = VoiceSearch()
    static let defaultsKey = "voiceSearch"

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: Self.defaultsKey); if !enabled { stop() } } }
    @Published var listening = false
    @Published var message: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onText: ((String, Bool) -> Void)?

    private init() { enabled = UserDefaults.standard.bool(forKey: Self.defaultsKey) }

    /// What the microphone and speech permissions are now, for Settings.
    var permissionSummary: String {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio), sp = SFSpeechRecognizer.authorizationStatus()
        if mic == .denied || sp == .denied { return "Denied in System Settings > Privacy & Security (Microphone, Speech Recognition)." }
        if mic == .authorized && sp == .authorized { return "Allowed." }
        return "macOS will ask the first time you press the microphone."
    }

    var onDeviceAvailable: Bool { SFSpeechRecognizer(locale: Locale.current)?.supportsOnDeviceRecognition ?? false }

    func toggle(_ handler: @escaping (String, Bool) -> Void) {
        if listening { stop(); return }
        onText = handler; message = nil
        SFSpeechRecognizer.requestAuthorization { sp in
            DispatchQueue.main.async {
                guard sp == .authorized else { self.message = "Speech recognition is not allowed. Turn it on in System Settings > Privacy & Security > Speech Recognition."; return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else { self.message = "The microphone is not allowed. Turn it on in System Settings > Privacy & Security > Microphone."; return }
                        self.begin()
                    }
                }
            }
        }
    }

    private func begin() {
        guard let rec = SFSpeechRecognizer(locale: Locale.current), rec.isAvailable else { message = "Speech recognition is not available for this language."; return }
        guard rec.supportsOnDeviceRecognition else {
            message = "This language has no on-device speech model, so Passage will not listen (the audio would leave your Mac). Add the language under System Settings > Keyboard > Dictation."
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak req] buf, _ in req?.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { message = "Could not start the microphone."; cleanup(); return }
        listening = true
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let r = result { self.onText?(r.bestTranscription.formattedString, r.isFinal) }
                if error != nil || result?.isFinal == true { self.stop() }
            }
        }
    }

    func stop() {
        guard listening || task != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        cleanup()
    }

    private func cleanup() {
        task?.cancel(); task = nil; request = nil; listening = false
    }
}
