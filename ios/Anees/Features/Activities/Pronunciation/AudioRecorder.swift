import Foundation

#if os(iOS)
import AVFoundation
#endif

/// Records a short clip of a child saying one letter.
///
/// **The format is not negotiable.** The backend decodes with `soundfile`,
/// which has no AAC support, and `AVAudioRecorder` defaults to m4a. Recording
/// anything but Linear PCM WAV produces an upload the server cannot read.
/// 16 kHz mono is also the model's native rate, so nothing is resampled
/// anywhere in the path.
///
/// The file is written to a temporary directory and **deleted after upload**.
/// A child's voice is not stored — not on the device and not on the server.
@MainActor
final class AudioRecorder: NSObject, ObservableObject {

    enum State: Equatable {
        case idle
        case denied
        case recording
        case recorded(seconds: TimeInterval)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Double = 0

    /// Recordings longer than this are not a letter. Matches the backend's own
    /// ceiling so the child is stopped here rather than by a rejection.
    static let maximumSeconds: TimeInterval = 10

    private var url: URL?
    private var startedAt: Date?

    #if os(iOS)
    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    #endif

    var isRecording: Bool { state == .recording }

    // MARK: - Permission

    func requestPermission() async -> Bool {
        #if os(iOS)
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        #else
        true
        #endif
    }

    // MARK: - Recording

    func start() async {
        #if os(iOS)
        guard await requestPermission() else {
            state = .denied
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            // `.playAndRecord` rather than `.record`: the child listens to the
            // example immediately before recording, and switching categories
            // between the two adds an audible gap.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)

            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("anees-\(UUID().uuidString).wav")

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]

            let recorder = try AVAudioRecorder(url: destination, settings: settings)
            recorder.isMeteringEnabled = true
            recorder.record(forDuration: Self.maximumSeconds)

            self.recorder = recorder
            self.url = destination
            self.startedAt = .now
            state = .recording
            startMetering()
        } catch {
            state = .idle
        }
        #else
        state = .idle
        #endif
    }

    func stop() {
        #if os(iOS)
        recorder?.stop()
        meterTimer?.invalidate()
        meterTimer = nil
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif

        level = 0
        let elapsed = startedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        state = .recorded(seconds: elapsed)
    }

    /// Reads the clip and removes the file.
    ///
    /// Deleted whether or not the upload succeeds: keeping a child's voice on
    /// disk for a retry is not worth the retry.
    func takeRecording() -> Data? {
        guard let url else { return nil }
        defer {
            try? FileManager.default.removeItem(at: url)
            self.url = nil
        }
        return try? Data(contentsOf: url)
    }

    /// Any `anees-*.wav` a crash or a killed app left behind — after the
    /// account is deleted, nothing of a child's voice may remain.
    nonisolated static func removeLeftoverRecordings(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("anees-") && file.pathExtension == "wav" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func reset() {
        if let url { try? FileManager.default.removeItem(at: url) }
        url = nil
        startedAt = nil
        level = 0
        state = .idle
    }

    // MARK: - Level meter

    private func startMetering() {
        #if os(iOS)
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let recorder = self.recorder else { return }
                recorder.updateMeters()
                // -60 dB reads as silence, 0 dB as clipping. Normalised so the
                // meter responds to a child's voice rather than sitting flat.
                let power = Double(recorder.averagePower(forChannel: 0))
                self.level = max(0, min(1, (power + 60) / 60))

                if recorder.currentTime >= Self.maximumSeconds {
                    self.stop()
                }
            }
        }
        #endif
    }
}
