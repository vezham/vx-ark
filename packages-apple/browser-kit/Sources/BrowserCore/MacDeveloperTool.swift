#if os(macOS)
import AppKit
import CryptoKit
import Security
import WebKit

/// Ark developer tools are signed bundles with an NSViewController principal class.
/// The catalog's detached signature authenticates the complete ZIP before it is expanded.
@MainActor
final class MacDeveloperTool {
    struct Package: Decodable {
        let url: URL
        let signature: String
        let bytes: Int
    }

    enum Failure: LocalizedError {
        case unavailable, invalid, restart
        var errorDescription: String? {
            switch self {
            case .unavailable: "This build needs a signing team and a developer tools verification key."
            case .invalid: "The developer tool did not pass package validation."
            case .restart: "Restart Ark to use the updated developer tool."
            }
        }
    }

    private static var loaded = [String: URL]()
    private final class ToolWindow: NSWindowController, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            MacDeveloperTool.windows.removeAll { $0 === self }
        }
    }
    private static var windows = [ToolWindow]()

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 40 && id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }

    private static func root(_ id: String) throws -> URL {
        guard validID(id), let appID = Bundle.main.bundleIdentifier else { throw Failure.invalid }
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true).appending(path: "\(appID)/DeveloperTools/\(id)")
    }

    private static func selected(_ id: String) throws -> URL {
        let folder = try root(id)
        let version = try String(contentsOf: folder.appending(path: "current"), encoding: .utf8)
        guard UUID(uuidString: version) != nil else { throw Failure.invalid }
        return folder.appending(path: "\(version)/Tool.bundle")
    }

    static var installedIDs: [String] {
        guard let folder = try? root("index").deletingLastPathComponent(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { validID($0) && (try? selected($0)) != nil }.sorted()
    }

    private static func team() throws -> String {
        var own: SecStaticCode?
        var details: CFDictionary?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &own) == errSecSuccess, let own,
              SecCodeCopySigningInformation(own, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let value = (details as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              value.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else { throw Failure.unavailable }
        return value
    }

    private static func validate(_ url: URL, id: String, team: String) throws -> Bundle {
        guard validID(id) else { throw Failure.invalid }
        let identifier = "app.vezham.ark.devtools.\(id)"
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"\(identifier)\""
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), requirement) == errSecSuccess,
              let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier,
              (bundle.object(forInfoDictionaryKey: "ArkDeveloperToolAPI") as? NSNumber)?.intValue == 1 else { throw Failure.invalid }
        return bundle
    }

    static func install(_ package: Package, id: String, feed: URL) async throws {
        let team = try team()
        guard let keyText = Bundle.main.object(forInfoDictionaryKey: "ArkDeveloperToolsPublicKey") as? String,
              let keyData = Data(base64Encoded: keyText), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else { throw Failure.unavailable }
        guard validID(id), package.url.scheme == "https", package.url.host == feed.host,
              package.url.port == feed.port, package.url.user == nil, package.url.password == nil,
              (1...64*1024*1024).contains(package.bytes), let signature = Data(base64Encoded: package.signature)
        else { throw Failure.invalid }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: package.url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == package.url,
              http.expectedContentLength < 0 || http.expectedContentLength == package.bytes else { throw Failure.invalid }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < package.bytes else { throw Failure.invalid }
            bytes.append(byte)
        }
        guard bytes.count == package.bytes, key.isValidSignature(signature, for: bytes) else { throw Failure.invalid }
        let folder = try root(id)
        let version = UUID().uuidString
        let stage = folder.appending(path: version)
        let fm = FileManager.default
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: stage) } }
        let archive = stage.appending(path: "download.zip")
        try bytes.write(to: archive)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, stage.path]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { result in
                if result.terminationStatus == 0 { continuation.resume() }
                else { continuation.resume(throwing: Failure.invalid) }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        try fm.removeItem(at: archive)
        _ = try validate(stage.appending(path: "Tool.bundle"), id: id, team: team)
        let old = try? selected(id)
        try version.write(to: folder.appending(path: "current"), atomically: true, encoding: .utf8)
        committed = true
        if let old, old != loaded[id] { try? fm.removeItem(at: old.deletingLastPathComponent()) }
    }

    static func open(_ id: String, page: WKWebView) throws {
        let url = try selected(id)
        guard loaded[id] == nil || loaded[id] == url else { throw Failure.restart }
        let bundle = try validate(url, id: id, team: team())
        guard let type = bundle.principalClass as? NSViewController.Type else { throw Failure.invalid }
        loaded[id] = url
        let controller = type.init()
        controller.representedObject = page
        let window = NSWindow(contentViewController: controller)
        window.title = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? id
        let holder = ToolWindow(window: window)
        window.delegate = holder
        windows.append(holder)
        holder.showWindow(nil)
    }
}
#endif
