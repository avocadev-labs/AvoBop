import AVFoundation
import Combine
import Foundation

/// The SOUND tab's state (D20): listens to one audio input and tells, per strike, whether sound came back and how
/// late. AppModel feeds it the strikes it reads from the engine; the input is read at the UI's refresh rate.
@MainActor
final class SoundDetector: ObservableObject {
    @Published private(set) var devices: [InputDevice] = []
    @Published private(set) var check = SoundCheck()
    /// Why it is not listening ("" = listening or switched off).
    @Published private(set) var problem = ""
    @Published private(set) var listening = false
    /// LISTEN on/off, remembered across launches.
    @Published var enabled: Bool { didSet { store(enabled, AppConstants.DefaultsKey.soundListening); restart() } }
    /// The chosen input's CoreAudio UID ("" = the system default input).
    @Published var deviceUID: String { didSet { store(deviceUID, AppConstants.DefaultsKey.soundDevice); restart() } }
    /// 1-based channel, 0 = the loudest of all.
    @Published var channel: Int { didSet { store(channel, AppConstants.DefaultsKey.soundChannel); restart() } }
    @Published var thresholdDb: Double { didSet { store(thresholdDb, AppConstants.DefaultsKey.soundThreshold); applySettings() } }
    @Published var windowMs: Double { didSet { store(windowMs, AppConstants.DefaultsKey.soundWindow); applySettings() } }

    private var input: AudioInput?
    /// Each quadrant's strike count as last seen, so one strike is checked once.
    private var seenStrikes = [0, 0, 0, 0]

    /// - Parameter autostart: listen at once when LISTEN was on last time (false in the snapshot demo and self-test)
    init(autostart: Bool) {
        let d = UserDefaults.standard, defaults = SoundCheckSettings()
        enabled = autostart && d.bool(forKey: AppConstants.DefaultsKey.soundListening)
        deviceUID = d.string(forKey: AppConstants.DefaultsKey.soundDevice) ?? ""
        channel = d.integer(forKey: AppConstants.DefaultsKey.soundChannel)
        thresholdDb = d.object(forKey: AppConstants.DefaultsKey.soundThreshold) as? Double ?? defaults.thresholdDb
        windowMs = d.object(forKey: AppConstants.DefaultsKey.soundWindow) as? Double ?? defaults.windowMs
        applySettings()
        guard autostart else { return }
        refreshDevices()
        restart()
    }

    /// The device listened to (the chosen one, else the system default input).
    var device: InputDevice? {
        devices.first { $0.uid == deviceUID } ?? InputDevice.defaultInput().flatMap { id in devices.first { $0.id == id } }
    }

    func refreshDevices() { devices = InputDevice.all() }

    /// Clears tallies and the log.
    func reset() { check.reset() }

    /// One UI refresh: new strikes from the engine snapshot, then the input recorded since the last call.
    /// - Parameter live: the engine's snapshot
    func refresh(_ live: LiveSnapshot) {
        var next = check
        for q in 0..<4 where live.strikeCount[q] != seenStrikes[q] {
            if live.strikeCount[q] > seenStrikes[q] && listening { next.strike(q, at: live.strikeAt[q]) }
            seenStrikes[q] = live.strikeCount[q]
        }
        guard listening, let input else { return }
        next.audio(input.drain())
        next.evaluate(now: LiveSnapshot.now(), slack: AppConstants.SoundCheck.slackSeconds)
        check = next
    }

    private func applySettings() {
        check.settings.thresholdDb = clamp(thresholdDb, AppConstants.SoundCheck.thresholdRange.lowerBound,
                                           AppConstants.SoundCheck.thresholdRange.upperBound)
        check.settings.windowMs = clamp(windowMs, AppConstants.SoundCheck.windowMsRange.lowerBound,
                                        AppConstants.SoundCheck.windowMsRange.upperBound)
    }

    /// Closes the current input and, when LISTEN is on, opens the chosen one (asking for microphone access once).
    private func restart() {
        input?.stop()
        input = nil
        listening = false
        problem = ""
        guard enabled else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self, self.enabled else { return }
                    if granted { self.open() } else { self.problem = SoundDetector.deniedText }
                }
            }
        default: problem = SoundDetector.deniedText
        }
    }

    private func open() {
        if devices.isEmpty { refreshDevices() }
        guard let device else { problem = "No audio input found"; return }
        let next = AudioInput(device: device, channel: channel > 0 ? channel : nil)
        do {
            try next.start()
            input = next
            listening = true
        } catch { problem = "\(device.name): \(error)" }
    }

    private func store(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    private static let deniedText = "Microphone access is off: System Settings › Privacy & Security › Microphone › AVO BOP"
}
