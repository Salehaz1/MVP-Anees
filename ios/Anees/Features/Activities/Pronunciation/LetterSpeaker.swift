import Foundation

#if os(iOS)
import AVFoundation
#endif

/// Speaks the example pronunciation of a letter.
///
/// Uses the device's `ar-SA` voice, which is the approach agreed in Phase 9:
/// the curated Noorani recordings are gated on a licensing decision that has
/// not been made, and on-device speech needs no assets and no permission from
/// anyone.
///
/// The backend decides which to use. `/pronunciation/reference/{letter}`
/// returns `source: "recording"` with a URL once clips exist, and
/// `source: "device_tts"` with vowelled text until then — so switching later is
/// a server change, not an app release.
@MainActor
final class LetterSpeaker: NSObject, ObservableObject {
    @Published private(set) var isSpeaking = false

    #if os(iOS)
    private let synthesizer = AVSpeechSynthesizer()
    #endif

    override init() {
        super.init()
        #if os(iOS)
        synthesizer.delegate = self
        #endif
    }

    /// Speaks the letter.
    ///
    /// `text` is the vowelled form the backend supplies — the letter plus a
    /// fatḥa — so the synthesiser produces the letter's *sound* ("ba") rather
    /// than reading its alphabet name ("bāʾ"). A child imitating the name would
    /// learn the wrong thing.
    func speak(_ text: String) {
        #if os(iOS)
        guard !text.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .spokenAudio, options: [.duckOthers]
            )
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Speech is a hint, not the exercise. A session that will not
            // configure should not block recording.
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ar-SA")
            ?? AVSpeechSynthesisVoice(language: "ar")
        // Slower than default. A single letter at conversational rate is over
        // before a six-year-old has focused on it.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.7
        utterance.preUtteranceDelay = 0.1

        isSpeaking = true
        synthesizer.speak(utterance)
        #endif
    }

    func stop() {
        #if os(iOS)
        synthesizer.stopSpeaking(at: .immediate)
        #endif
        isSpeaking = false
    }

    /// Whether the device has any Arabic voice installed.
    ///
    /// Not guaranteed: Arabic speech is a downloadable voice on some devices.
    /// The screen tells the child to try imitating from the letter shape rather
    /// than silently playing nothing.
    static var hasArabicVoice: Bool {
        #if os(iOS)
        AVSpeechSynthesisVoice.speechVoices().contains {
            $0.language.hasPrefix("ar")
        }
        #else
        false
        #endif
    }
}

#if os(iOS)
extension LetterSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.isSpeaking = false }
    }
}
#endif
