#if os(macOS)
import Foundation
import Testing
@testable import WebKitEngine

@Suite struct PasswordExtensionTests {
    @Test func appleHelperCannotBeShadowedByProfileRegistration() throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let id = WebKitEngine.iCloudPasswordsID
        let executable = "/usr/bin/true"
        for name in [ExtensionNative.passwordsHost, "test.example"] {
            let entry: [String: Any] = [
                "name": name, "type": "stdio", "path": executable,
                "allowed_origins": ["chrome-extension://\(id)/"]
            ]
            try JSONSerialization.data(withJSONObject: entry).write(to: folder.appending(path: name + ".json"))
        }
        // Resolve paths only. These tests never run a helper or ask for a password.
        let ordinary = try ExtensionNative.host("test.example", for: id, in: [folder])
        #expect(ordinary.path == executable)
        let apple = try? ExtensionNative.host(ExtensionNative.passwordsHost, for: id, in: [folder])
        #expect(apple?.path != executable)
        #expect(WebKitEngine.hasPasswordHelper() == (apple != nil))
    }

    @Test func unknownExtensionCannotUseApplesHost() {
        guard #available(macOS 15.4, *) else { return }
        let otherID = String(repeating: "a", count: 32)
        #expect(throws: ExtensionNative.Refused.self) {
            try ExtensionNative.host(ExtensionNative.passwordsHost, for: otherID)
        }
    }
}
#endif
