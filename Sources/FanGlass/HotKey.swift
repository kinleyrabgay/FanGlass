import Carbon.HIToolbox

/// Control-Option-Command-F anywhere toggles Full Blast.
@MainActor enum HotKey {
    static var action: (() -> Void)?

    static func register(_ action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, nil)
        var reference: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey | cmdKey),
                            EventHotKeyID(signature: 0x46474C53, id: 1),
                            GetApplicationEventTarget(), 0, &reference)
    }
}
