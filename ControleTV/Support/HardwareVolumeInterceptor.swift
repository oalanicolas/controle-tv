import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Pure decision logic for mapping hardware volume changes to TV volume keys.
enum HardwareVolumeLogic {
    enum Direction: Equatable { case up, down, none }

    /// Direction from the parked neutral level to the newly observed system volume.
    static func direction(observed: Float, neutral: Float, threshold: Float = 0.005) -> Direction {
        let delta = observed - neutral
        if delta > threshold { return .up }
        if delta < -threshold { return .down }
        return .none
    }

    /// Neutral parking level: always the midpoint so both buttons keep working.
    static let neutral: Float = 0.5
}

/// While the remote is on screen and the app is active, the iPhone side volume buttons
/// control the TV volume instead of the iPhone volume. Uses an ambient, mix-with-others
/// audio session (never interrupts other audio) and a nearly invisible MPVolumeView to
/// suppress the system HUD. The user's original volume is restored on deactivation.
@MainActor
final class HardwareVolumeInterceptor: ObservableObject {
    static let enabledKey = "com.alanicolas.controletv.hardwareVolumeButtons.v1"

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private var onStep: ((HardwareVolumeLogic.Direction) -> Void)?
    private var observation: NSKeyValueObservation?
    private var volumeView: MPVolumeView?
    private var originalVolume: Float?
    /// The restore is asynchronous: reactivating right after it would read the parked level as the user's volume.
    private var lastRestore: (volume: Float, date: Date)?
    private var lastObserved: Float = HardwareVolumeLogic.neutral
    private(set) var isActive = false

    init() {
        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
            isEnabled = true
        } else {
            isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
    }

    func setHandler(_ handler: @escaping (HardwareVolumeLogic.Direction) -> Void) {
        onStep = handler
    }

    private var slider: UISlider? {
        volumeView?.subviews.compactMap { $0 as? UISlider }.first
    }

    func activate() {
        guard isEnabled, !isActive else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return
        }

        if volumeView == nil {
            let view = MPVolumeView(frame: CGRect(x: -4000, y: -4000, width: 120, height: 30))
            view.alpha = 0.001
            view.isUserInteractionEnabled = false
            volumeView = view
        }
        if let view = volumeView, view.superview == nil, let window = Self.keyWindow() {
            window.addSubview(view)
        }

        if let lastRestore, Date().timeIntervalSince(lastRestore.date) < 1 {
            originalVolume = lastRestore.volume
        } else {
            originalVolume = session.outputVolume
        }
        lastObserved = session.outputVolume
        isActive = true

        // Park at neutral shortly after the view is attached so the slider exists.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.isActive else { return }
            self.parkAtNeutral()
            self.startObserving()
        }
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        observation?.invalidate()
        observation = nil
        if let original = originalVolume {
            lastRestore = (original, Date())
            setSystemVolume(original)
        }
        originalVolume = nil
        let view = volumeView
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.isActive else { return }
            view?.removeFromSuperview()
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func startObserving() {
        observation?.invalidate()
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let newValue = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.handleVolumeChange(newValue)
            }
        }
    }

    private func handleVolumeChange(_ value: Float) {
        guard isActive else { return }
        // Parking reports exactly the neutral level, so quick presses need no time window to tell them apart.
        let reference = slider == nil ? lastObserved : HardwareVolumeLogic.neutral
        lastObserved = value
        let dir = HardwareVolumeLogic.direction(observed: value, neutral: reference)
        guard dir != .none else { return }
        onStep?(dir)
        parkAtNeutral()
    }

    private func parkAtNeutral() {
        setSystemVolume(HardwareVolumeLogic.neutral)
    }

    private func setSystemVolume(_ value: Float) {
        guard let slider else { return }
        slider.setValue(value, animated: false)
        slider.sendActions(for: .valueChanged)
        slider.sendActions(for: .touchUpInside)
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first
    }
}
