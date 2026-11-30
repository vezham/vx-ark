#if os(macOS)
import Foundation
import CryptoKit
import BrowserCore

/// Files WebKit can register and extension-scoped definitions that survive a prepared-copy rebuild.
@MainActor
enum ExtensionUserScripts {
    private struct Lease {
        let token: String
        let expires: Date
    }
    private static var leases: [String: Lease] = [:]

    static func releaseLease(for id: String) { leases.removeValue(forKey: id) }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "Ark.ExtensionUserScripts", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func store(_ id: String) -> URL {
        AppFolders.support.appending(path: "ExtensionUserScripts", directoryHint: .isDirectory)
            .appending(path: ExtensionCompat.folderName(for: id), directoryHint: .isDirectory)
            .appending(path: "scripts.json")
    }

    static func handle(_ body: [String: Any], id: String, folder: URL) throws -> Any {
        let action = body["action"] as? String
        if action == "acquire" {
            if let current = leases[id], current.expires > .now { return "" }
            let token = UUID().uuidString
            leases[id] = Lease(token: token, expires: Date().addingTimeInterval(120))
            return token
        }
        guard let token = body["token"] as? String, let lease = leases[id],
              lease.token == token, lease.expires > .now else { throw failure("User-script operation lease expired") }
        if action == "release" { leases.removeValue(forKey: id); return true }
        switch action {
        case "list":
            let url = store(id)
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            let data = try Data(contentsOf: url)
            guard data.count <= 5_000_000, let scripts = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw failure("User-script registrations could not be read")
            }
            return scripts
        case "save":
            guard let scripts = body["scripts"] as? [[String: Any]], scripts.count <= 256,
                  scripts.allSatisfy({ ($0["id"] as? String).map { !$0.isEmpty && $0.utf8.count <= 200 } == true }),
                  Set(scripts.compactMap { $0["id"] as? String }).count == scripts.count,
                  JSONSerialization.isValidJSONObject(scripts) else { throw failure("Invalid user-script registrations") }
            let data = try JSONSerialization.data(withJSONObject: scripts)
            guard data.count <= 5_000_000 else { throw failure("User-script registrations are too large") }
            let url = store(id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        case "file":
            guard let script = body["script"] as? [String: Any],
                  let sources = script["js"] as? [[String: Any]], !sources.isEmpty, sources.count <= 64 else {
                throw failure("A user script needs JavaScript sources")
            }
            let root = folder.resolvingSymlinksInPath().standardizedFileURL
            var code = ""
            for source in sources {
                if let inline = source["code"] as? String {
                    code += inline + "\n;\n"
                } else if let name = source["file"] as? String, !name.hasPrefix("/") {
                    let file = root.appending(path: name).resolvingSymlinksInPath().standardizedFileURL
                    guard file.path.hasPrefix(root.path + "/"),
                          let size = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                          size.isRegularFile == true, let bytes = size.fileSize, bytes <= 1_000_000 else {
                        throw failure("User-script file must be inside the extension")
                    }
                    code += try String(contentsOf: file, encoding: .utf8) + "\n;\n"
                } else { throw failure("Invalid user-script source") }
                guard code.utf8.count <= 1_000_000 else { throw failure("User script is too large") }
            }
            func globs(_ key: String) throws -> String {
                let values = script[key] as? [String] ?? []
                guard values.count <= 256, values.allSatisfy({ $0.utf8.count <= 2_048 }),
                      let json = String(data: try JSONSerialization.data(withJSONObject: values), encoding: .utf8) else {
                    throw failure("Invalid user-script globs")
                }
                return json
            }
            let include = try globs("includeGlobs"), exclude = try globs("excludeGlobs")
            let text = #"""
            ark_user_script: {
              if ((() => {
                const href = location.href;
                const glob = g => new RegExp('^' + g.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.') + '$');
                const include = \#(include), exclude = \#(exclude);
                return (include.length && !include.some(g => glob(g).test(href))) || exclude.some(g => glob(g).test(href));
              })()) break ark_user_script;
              {
            \#(code)
              }
            }
            """#
            let name = "us-" + SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".js"
            let directory = root.appending(path: "_ark_user_scripts", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard directory.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root.path + "/") else {
                throw failure("Invalid user-script directory")
            }
            try Data(text.utf8).write(to: directory.appending(path: name), options: .atomic)
            return "_ark_user_scripts/" + name
        default: throw failure("Unknown user-script action")
        }
    }
}
#endif
