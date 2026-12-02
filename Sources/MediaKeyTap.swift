import AppKit

/// Intercepts the keyboard volume keys (F10/F11/F12 media keys) through a CGEventTap.
/// Needs the Accessibility permission. Runs on the main run loop.
final class MediaKeyTap {
    enum Key { case up, down, mute }

    /// Return false to let macOS handle the key normally.
    var shouldHandle: () -> Bool = { false }
    /// Called on key down (and key repeat). `fine` = Shift+Option held.
    var onKey: (Key, _ fine: Bool) -> Void = { _, _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private static let systemDefinedEventType: UInt32 = 14   // NX_SYSDEFINED
    private static let auxControlButtonsSubtype: Int16 = 8   // NX_SUBTYPE_AUX_CONTROL_BUTTONS

    /// Returns false if the tap could not be created (no Accessibility permission yet).
    func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << Self.systemDefinedEventType)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<MediaKeyTap>.fromOpaque(context).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: context)
        else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == Self.systemDefinedEventType,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == Self.auxControlButtonsSubtype
        else { return Unmanaged.passUnretained(event) }

        let data = nsEvent.data1
        let keyCode = (data & 0xFFFF_0000) >> 16
        let keyDown = ((data & 0xFF00) >> 8) == 0x0A

        let key: Key
        switch keyCode {
        case 0: key = .up      // NX_KEYTYPE_SOUND_UP
        case 1: key = .down    // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute    // NX_KEYTYPE_MUTE
        default: return Unmanaged.passUnretained(event)
        }

        guard shouldHandle() else { return Unmanaged.passUnretained(event) }

        if keyDown {
            let flags = nsEvent.modifierFlags
            onKey(key, flags.contains(.shift) && flags.contains(.option))
        }
        return nil   // swallow both key down and key up so macOS doesn't show its "no volume" HUD
    }
}
