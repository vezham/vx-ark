import AppKit
import Carbon.HIToolbox

/// Reads shortcut characters the way macOS menus do: from the paired Latin
/// layout for non-Latin input, and from a layout's ⌘ layer when it defines one.
enum KeyLayout {
    private struct Layout {
        let data: Data

        init?(_ source: TISInputSource) {
            guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
            guard !data.isEmpty else { return nil }
        }

        func type(_ keyCode: UInt16, modifiers: Int, action: Int = kUCKeyActionDown) -> String? {
            data.withUnsafeBytes { raw -> String? in
                guard let base = raw.baseAddress else { return nil }
                let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
                var dead: UInt32 = 0
                var length = 0
                var typed = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    layout, keyCode, UInt16(action), UInt32(modifiers >> 8) & 0xFF, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, typed.count, &length, &typed
                )
                guard status == noErr, length > 0 else { return nil }
                return String(utf16CodeUnits: typed, count: length)
            }
        }

        func underCommand(_ keyCode: UInt16) -> String? {
            guard let plain = type(keyCode, modifiers: 0),
                  let command = type(keyCode, modifiers: cmdKey),
                  plain.lowercased() != command.lowercased()
            else { return nil }
            return command.lowercased()
        }

    }

    static func shortcut(_ keyCode: UInt16, flags: NSEvent.ModifierFlags, typed: String?) -> String {
        let fallback = typed?.lowercased() ?? ""
        guard !flags.isDisjoint(with: [.command, .control, .option]),
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        else { return fallback }

        if !isLatin(current) {
            return pairedLatin()?.type(keyCode, modifiers: 0, action: kUCKeyActionDisplay)?
                .lowercased() ?? fallback
        }
        if flags.contains(.command), let source = TISCopyCurrentKeyboardLayoutInputSource(),
           let key = Layout(source.takeRetainedValue())?.underCommand(keyCode) { return key }
        return fallback
    }

    private static func pairedLatin() -> Layout? {
        TISCopyCurrentASCIICapableKeyboardLayoutInputSource().flatMap { Layout($0.takeRetainedValue()) }
    }

    private static func isLatin(_ source: TISInputSource) -> Bool {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return true }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
    }
}
