import AVFoundation
import Foundation
import Observation

/// 朗读。系统 TTS，离线。新的朗读会打断正在读的。
@MainActor
@Observable
final class SpeechService: NSObject {
    static let shared = SpeechService()

    private let synth = AVSpeechSynthesizer()
    private(set) var isSpeaking = false
    /// 整段朗读时，当前读到的范围（相对传入的文本）。
    private(set) var speakingRange: NSRange?

    override private init() {
        super.init()
        synth.delegate = self
    }

    /// 可选的英文语音。
    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { ($0.language, $1.quality.rawValue, $0.name) < ($1.language, $0.quality.rawValue, $1.name) }
    }

    func speak(_ text: String, accent: String? = nil, rate: Float? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        activateSession()
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: t)
        let prefs = Prefs.current
        let voiceId = prefs.string(forKey: Prefs.voiceId) ?? ""
        // 含汉字的文字（中英夹杂的句子）用中文语音读
        let hasHan = t.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        let lang = hasHan ? "zh-CN" : (accent ?? prefs.string(forKey: Prefs.accent) ?? "en-US")
        if !hasHan, !voiceId.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceId), accent == nil || v.language == lang {
            u.voice = v
        } else {
            u.voice = Self.bestVoice(for: lang)
        }
        u.rate = rate ?? Float(prefs.double(forKey: Prefs.speechRate))
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
    }

    private static func bestVoice(for lang: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == lang }
        return voices.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: lang)
    }

    private var sessionActive = false
    private func activateSession() {
        guard !sessionActive else { return }
        let s = AVAudioSession.sharedInstance()
        // 静音开关打开时也能听到朗读；不打断其他 App 的音乐，只是压低。
        try? s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? s.setActive(true)
        sessionActive = true
    }

    private func deactivateSession() {
        guard sessionActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionActive = false
    }
}

extension SpeechService: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = true }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance u: AVSpeechUtterance) {
        Task { @MainActor in self.speakingRange = r }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    private func finished() {
        if !synth.isSpeaking {
            isSpeaking = false
            speakingRange = nil
            deactivateSession()
        }
    }
}
