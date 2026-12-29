import AVFoundation
import CoreMotion
import UIKit

/// Tiene viva l'app mentre ti addormenti e si accorge se usi il telefono.
/// Lo sblocco è il segnale principale. Il movimento è un aiuto in più: iOS può sospenderlo in background.
@MainActor
final class PhoneSensor {
    static let shared = PhoneSensor()

    private let motion = CMMotionManager()
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var wasUnlocked = true
    private var rest: CMAcceleration?
    private var last: CMAcceleration?
    private var stillSince: Date?
    private(set) var running = false

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in PhoneSensor.shared.resumeAudio() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in PhoneSensor.shared.restartMotion() }
        }
    }

    func start() {
        guard !running else { return }
        running = true
        wasUnlocked = UIApplication.shared.isProtectedDataAvailable
        if let url = Bundle.main.url(forResource: "silenzio", withExtension: "wav") {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1
        }
        resumeAudio()
        restartMotion()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in PhoneSensor.shared.tick() }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        timer?.invalidate()
        timer = nil
        motion.stopAccelerometerUpdates()
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func resumeAudio() {
        guard running else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        player?.play()
    }

    private func tick() {
        guard running else { return }
        guard NightStore.shared.isFallingAsleep else { stop(); return }
        if player?.isPlaying != true { resumeAudio() }
        // Sbloccare o bloccare il telefono vuol dire che sei sveglio in quel momento.
        let unlocked = UIApplication.shared.isProtectedDataAvailable
        if unlocked != wasUnlocked {
            wasUnlocked = unlocked
            report()
        }
        readMotion()
    }

    private func restartMotion() {
        guard running, motion.isAccelerometerAvailable else { return }
        motion.stopAccelerometerUpdates()
        motion.accelerometerUpdateInterval = 0.2
        motion.startAccelerometerUpdates()
        rest = nil
        last = nil
        stillSince = nil
    }

    /// Conta solo un cambio netto di inclinazione, non un colpetto al materasso.
    private func readMotion() {
        guard let now = motion.accelerometerData?.acceleration else { return }
        defer { last = now }
        guard let last else { return }
        if angle(now, last) < 4 {
            let since = stillSince ?? Date()
            stillSince = since
            if rest == nil, Date().timeIntervalSince(since) > 8 { rest = now }
        } else {
            stillSince = nil
        }
        if let rest, angle(now, rest) > 35 {
            self.rest = nil
            report()
        }
    }

    private func angle(_ a: CMAcceleration, _ b: CMAcceleration) -> Double {
        let dot = a.x * b.x + a.y * b.y + a.z * b.z
        let size = sqrt(a.x * a.x + a.y * a.y + a.z * a.z) * sqrt(b.x * b.x + b.y * b.y + b.z * b.z)
        guard size > 0.01 else { return 0 }
        return acos(max(-1, min(1, dot / size))) * 180 / .pi
    }

    private func report() {
        Task { await NightStore.shared.sensedAwake() }
    }
}
