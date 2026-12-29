import Carbon.HIToolbox

/// ⇧⌘E, only while Claude is in front: the other apps keep theirs.
@MainActor final class HotKey {
    private var key: EventHotKeyRef?
    private let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            let me = Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue()
            MainActor.assumeIsolated { me.run() }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn { RegisterEventHotKey(UInt32(kVK_ANSI_E), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 0x42415241, id: 1), GetApplicationEventTarget(), 0, &key) }
            else if let key { UnregisterEventHotKey(key); self.key = nil }
        }
    }
}
