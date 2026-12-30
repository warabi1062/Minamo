import AppKit
import Carbon.HIToolbox
import MinamoCore

/// ほかのアプリが前面でも効くホットキー。追加の権限がいらない RegisterEventHotKey を使う。
@MainActor
final class HotKeyCenter {
    var onPress: ((UUID) -> Void)?

    private static let signature: OSType = 0x4D4E_4D4F // 'MNMO'
    private var registered: [UInt32: (id: UUID, reference: EventHotKeyRef)] = [:]
    private var nextNumber: UInt32 = 1
    private var handler: EventHandlerRef?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context!).takeUnretainedValue()
            let number = key.id
            MainActor.assumeIsolated {
                if let id = center.registered[number]?.id { center.onPress?(id) }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ keys: [(UUID, HotKey)]) {
        for entry in registered.values { UnregisterEventHotKey(entry.reference) }
        registered = [:]
        for (id, key) in keys {
            guard let reference = makeReference(key, number: nextNumber) else { continue }
            registered[nextNumber] = (id, reference)
            nextNumber += 1
        }
    }

    func canRegister(_ key: HotKey) -> Bool {
        guard let reference = makeReference(key, number: 0) else { return false }
        UnregisterEventHotKey(reference)
        return true
    }

    private func makeReference(_ key: HotKey, number: UInt32) -> EventHotKeyRef? {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key.keyCode, key.modifiers, EventHotKeyID(signature: Self.signature, id: number),
            GetApplicationEventTarget(), 0, &reference)
        return status == noErr ? reference : nil
    }
}

extension HotKey {
    /// 押されたキーから作る。修飾キーなしは、普段の文字入力を奪ってしまうので F1〜F20 だけ認める。
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let functionKey = Self.functionKeys[Int(event.keyCode)]
        guard functionKey != nil || !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }

        var modifiers = 0
        var label = ""
        if flags.contains(.control) { modifiers |= controlKey; label += "⌃" }
        if flags.contains(.option) { modifiers |= optionKey; label += "⌥" }
        if flags.contains(.shift) { modifiers |= shiftKey; label += "⇧" }
        if flags.contains(.command) { modifiers |= cmdKey; label += "⌘" }

        let name = functionKey ?? Self.namedKeys[Int(event.keyCode)]
            ?? event.characters(byApplyingModifiers: [])?.uppercased()
        guard let name, !name.isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), label: label + name)
    }

    private static let functionKeys: [Int: String] = {
        let codes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        return Dictionary(uniqueKeysWithValues: codes.enumerated().map { ($1, "F\($0 + 1)") })
    }()

    private static let namedKeys: [Int: String] = [
        kVK_Space: "スペース", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}
