import AppKit
import AuthenticationServices
import LocalAuthentication

/// WebKit owns the site's WebAuthn request and its system sheet. These
/// settings only report capabilities, never enumerate or copy credentials.
@MainActor
enum WebsiteSignIn {
    enum Passkeys: String {
        case unavailable = "Unavailable in this build"
        case setup = "Set up in macOS"
        case ask = "Ask for access"
        case denied = "Access denied"
        case allowed = "Allowed"
    }

    static func passkeys(entitled: Bool) -> Passkeys {
        guard entitled else { return .unavailable }
        if #available(macOS 26.2, *), !ASAuthorizationWebBrowserPublicKeyCredentialManager.isDeviceConfiguredForPasskeys {
            return .setup
        }
        switch ASAuthorizationWebBrowserPublicKeyCredentialManager().authorizationStateForPlatformCredentials {
        case .authorized: return .allowed
        case .denied: return .denied
        case .notDetermined: return .ask
        @unknown default: return .unavailable
        }
    }

    enum TouchID: String {
        case available = "Available"
        case notEnrolled = "No fingerprints enrolled"
        case locked = "Temporarily locked"
        case unavailable = "Unavailable"
    }

    static var touchID: TouchID {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        guard context.biometryType == .touchID else { return .unavailable }
        if available { return .available }
        switch error?.code {
        case LAError.biometryNotEnrolled.rawValue: return .notEnrolled
        case LAError.biometryLockout.rawValue: return .locked
        default: return .unavailable
        }
    }

    static func requestPasskeys(entitled: Bool) async -> Passkeys {
        let current = passkeys(entitled: entitled)
        guard current == .ask else { return current }
        let manager = ASAuthorizationWebBrowserPublicKeyCredentialManager()
        _ = await manager.requestAuthorizationForPublicKeyCredentials()
        return passkeys(entitled: entitled)
    }

    static func openPasswords() async throws {
        let url = URL(fileURLWithPath: "/System/Applications/Passwords.app", isDirectory: true)
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    static func openAutoFill() async throws {
        try await ASSettingsHelper.openCredentialProviderAppSettings()
    }
}
