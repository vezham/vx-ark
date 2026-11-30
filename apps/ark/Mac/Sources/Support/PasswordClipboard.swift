import AppKit

/// Clears only the secret Ark copied, leaving any later clipboard contents alone.
@MainActor
enum PasswordClipboard {
    private static var expiry: Task<Void, Never>?

    @discardableResult
    static func copy(_ password: String) -> Bool {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        guard item.setString(password, forType: .string) else { return false }
        // Clipboard managers may use these conventions to avoid storing secrets.
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        guard board.writeObjects([item]) else { return false }
        let version = board.changeCount
        expiry?.cancel()
        expiry = Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, board.changeCount == version else { return }
            board.clearContents()
            expiry = nil
        }
        return true
    }
}
