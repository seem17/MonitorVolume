import AppKit
import ApplicationServices
import Combine

/// App state. All published properties and public methods are main-thread only.
/// DDC I/O runs on `queue`, which is the only place `displays` is touched.
final class MonitorAudio: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var volume = 0
    @Published private(set) var maxVolume = 100
    @Published private(set) var muted = false
    @Published private(set) var status = "Looking for monitor..."
    @Published private(set) var outputName = ""
    @Published private(set) var keysActive = false
    @Published var keysEnabled: Bool {
        didSet {
            UserDefaults.standard.set(keysEnabled, forKey: Self.keysEnabledKey)
            updateKeyTap()
        }
    }

    var percent: Int { Int((Double(volume) * 100 / Double(maxVolume)).rounded()) }

    private static let keysEnabledKey = "keysEnabled"

    private let queue = DispatchQueue(label: "monitorvolume.ddc", qos: .userInitiated)
    private var displays: [DDCDisplay] = []          // queue only
    private var hardwareMute = false                  // monitor supports VCP 0x8D
    private var volumeBeforeMute = 0                  // used when mute is emulated with volume 0
    private var pendingVolumeWrite: DispatchWorkItem?
    private var accessibilityTimer: Timer?
    private let keyTap = MediaKeyTap()
    private let hud = VolumeHUD()
    private var observers: [NSObjectProtocol] = []

    init() {
        keysEnabled = UserDefaults.standard.object(forKey: Self.keysEnabledKey) as? Bool ?? true

        keyTap.shouldHandle = { [weak self] in self?.shouldHandleKeys() ?? false }
        keyTap.onKey = { [weak self] key, fine in self?.handle(key, fine: fine) }

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh(after: 1.5) })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh(after: 3) })

        refresh()
        updateKeyTap()
    }

    // MARK: - Actions

    func refresh(after delay: TimeInterval = 0) {
        outputName = SystemAudio.defaultOutputName() ?? "unknown"
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let found = DDCDisplay.externalDisplays()
            self.displays = found
            let volumeReading = found.first?.read(VCP.volume)
            let muteReading = found.first?.read(VCP.mute)

            DispatchQueue.main.async {
                self.apply(found: !found.isEmpty, volumeReading: volumeReading, muteReading: muteReading)
            }
        }
    }

    func step(up: Bool, fine: Bool = false, showHUD: Bool = false) {
        guard connected else { return }
        let stepSize = fine ? 1 : max(1, Int((Double(maxVolume) / 16).rounded()))
        let base = (muted && !hardwareMute) ? volumeBeforeMute : volume
        clearMute()
        applyVolume(base + (up ? stepSize : -stepSize))
        if showHUD { hud.show(percent: percent, muted: muted) }
    }

    func setVolume(_ value: Int) {
        guard connected else { return }
        clearMute()
        applyVolume(value)
    }

    func toggleMute(showHUD: Bool = false) {
        guard connected else { return }
        if muted {
            let restore = volumeBeforeMute
            clearMute()
            if !hardwareMute { applyVolume(restore) }
        } else {
            muted = true
            if hardwareMute {
                writeAll(VCP.mute, 1)
            } else {
                volumeBeforeMute = volume
                volume = 0
                writeVolume(0)
            }
        }
        if showHUD { hud.show(percent: percent, muted: muted) }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Private

    private func apply(found: Bool, volumeReading: (current: Int, max: Int)?, muteReading: (current: Int, max: Int)?) {
        connected = found
        guard found else {
            status = "No external monitor found (is it on?)"
            return
        }
        if let volumeReading {
            maxVolume = max(volumeReading.max, 1)
            volume = min(volumeReading.current, maxVolume)
            status = "Connected"
        } else {
            status = "Monitor found, but it didn't report volume"
        }
        if let muteReading, muteReading.current == 1 || muteReading.current == 2 {
            hardwareMute = true
            muted = muteReading.current == 1
        } else {
            hardwareMute = false
            if volume > 0 { muted = false }
        }
    }

    private func clearMute() {
        guard muted else { return }
        muted = false
        if hardwareMute { writeAll(VCP.mute, 2) }
    }

    private func applyVolume(_ value: Int) {
        volume = min(max(value, 0), maxVolume)
        writeVolume(volume)
    }

    /// Coalesces fast changes (slider drags, key repeat) into one DDC write.
    private func writeVolume(_ value: Int) {
        pendingVolumeWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.displays.forEach { $0.write(VCP.volume, value) }
        }
        pendingVolumeWrite = work
        queue.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    private func writeAll(_ code: UInt8, _ value: Int) {
        queue.async { [weak self] in
            self?.displays.forEach { $0.write(code, value) }
        }
    }

    private func shouldHandleKeys() -> Bool {
        keysEnabled && connected && !SystemAudio.defaultOutputHasVolumeControl()
    }

    private func handle(_ key: MediaKeyTap.Key, fine: Bool) {
        switch key {
        case .up: step(up: true, fine: fine, showHUD: true)
        case .down: step(up: false, fine: fine, showHUD: true)
        case .mute: toggleMute(showHUD: true)
        }
    }

    private func updateKeyTap() {
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        guard keysEnabled else {
            keyTap.stop()
            keysActive = false
            return
        }
        if keyTap.start() {
            keysActive = true
            return
        }
        keysActive = false
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        // Retry until the user grants Accessibility.
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if self.keyTap.start() {
                self.keysActive = true
                timer.invalidate()
            }
        }
    }
}
