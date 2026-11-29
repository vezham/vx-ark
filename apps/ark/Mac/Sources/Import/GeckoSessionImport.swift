import Foundation
import Compression
import BrowserCore

enum GeckoSessionImport {
    static let magic = Array("mozLz40\0".utf8)
    /// No session is anywhere near this unpacked; a header claiming more is
    /// a damaged one.
    static let limit = 160 << 20

    /// Convert Zen's gradient dots to Ark's portable RGB gradient.
    static func zenColours(_ theme: [String: Any]) -> [String] {
        let dots = theme["gradientColors"] as? [[String: Any]] ?? []
        let ordered = dots.filter { $0["isPrimary"] as? Bool == true } + dots.filter { $0["isPrimary"] as? Bool != true }
        return ordered.compactMap { dot in
            let components: [Double]
            if let list = dot["c"] as? [NSNumber], list.count == 3 {
                components = list.map(\.doubleValue)
            } else if let text = dot["c"] as? String, text.hasPrefix("#"), text.count == 7,
                      let value = UInt32(text.dropFirst(), radix: 16) {
                components = [Double(value >> 16), Double((value >> 8) & 255), Double(value & 255)]
            } else if let text = dot["c"] as? String, text.lowercased().hasPrefix("rgb("), text.hasSuffix(")") {
                components = text.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
                    .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            } else { return nil }
            guard components.count == 3, components.allSatisfy({ $0.isFinite && (0...255).contains($0) }) else { return nil }
            return String(format: "#%02X%02X%02X", Int(components[0].rounded()), Int(components[1].rounded()), Int(components[2].rounded()))
        }
    }

    static func zenGradient(_ theme: [String: Any]) -> SpaceGradient? {
        let angle = (theme["rotation"] as? NSNumber)?.doubleValue ?? 135
        let texture = (theme["texture"] as? NSNumber)?.doubleValue ?? 0
        return SpaceGradient(colours: zenColours(theme), angle: angle.isFinite ? angle : 135, grain: texture.isFinite && texture > 0)
    }

    static func zenHue(_ theme: [String: Any]) -> Double? {
        guard let colour = zenColours(theme).first, let rgb = UInt32(colour.dropFirst(), radix: 16) else { return nil }
        let r = Double(rgb >> 16), g = Double((rgb >> 8) & 255), b = Double(rgb & 255)
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        guard high > 0, delta >= 20.4, delta / high >= 0.2 else { return nil }
        let component = high == r ? (g - b) / delta : high == g ? 2 + (b - r) / delta : 4 + (r - g) / delta
        let degrees = (component * 60).truncatingRemainder(dividingBy: 360)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// Zen's built-in picture names and emoji map to Ark's existing SF Symbols.
    private static let zenSymbols: [String: String] = {
        let groups: [(String, [String])] = [
            ("airplane", ["airplane", "map", "location", "navigate", "planet"]),
            ("globe", ["globe", "globe-1"]),
            ("dumbbell", ["american-football", "baseball", "weight"]),
            ("cart", ["basket", "card", "wallet", "coins", "logo-usd", "shirt", "present"]),
            ("house", ["bed"]),
            ("book", ["book", "bookmark", "page", "logo-rss"]),
            ("briefcase", ["briefcase", "inbox", "mail", "stats-chart", "time", "call", "chat"]),
            ("paintpalette", ["brush", "palette", "shapes"]),
            ("camera", ["camera", "image"]),
            ("chevron.left.forwardslash.chevron.right", ["bug", "code", "logo-github", "extension-puzzle", "build", "construct"]),
            ("terminal", ["terminal"]),
            ("cup.and.saucer", ["cafe", "cutlery", "fast-food", "pizza", "egg", "ice-cream"]),
            ("gamecontroller", ["game-controller"]),
            ("heart", ["heart", "people"]),
            ("leaf", ["leaf", "water", "paw", "fish"]),
            ("lightbulb", ["lightning", "flame"]),
            ("brain.head.profile", ["flask", "nuclear"]),
            ("graduationcap", ["school"]),
            ("music.note", ["music", "volume-high"]),
            ("film", ["video", "ticket"]),
            ("sparkles", ["star", "star-1", "tada", "rocket"]),
            ("beach.umbrella", ["sun"]),
            ("briefcase", ["💼", "👔", "📊", "📈", "🗂"]),
            ("building.2", ["🏢", "🏛", "🏙"]),
            ("house", ["🏠", "🏡", "🛋"]),
            ("desktopcomputer", ["🖥"]), ("laptopcomputer", ["💻"]),
            ("terminal", ["⌨", "🧑‍💻", "👨‍💻", "👩‍💻"]),
            ("chevron.left.forwardslash.chevron.right", ["🧑‍🔧", "🛠", "🔧", "⚙"]),
            ("sparkles", ["✨", "🤖", "🪄", "⭐", "🌟"]),
            ("brain.head.profile", ["🧠"]), ("lightbulb", ["💡"]),
            ("gamecontroller", ["🎮", "🕹", "👾"]),
            ("beach.umbrella", ["🏖", "🌴", "⛱", "🏝"]),
            ("cup.and.saucer", ["☕", "🍵", "🫖"]),
            ("music.note", ["🎵", "🎶", "🎧", "🎸", "🎹"]),
            ("film", ["🎬", "🍿", "📺", "🎥"]),
            ("paintpalette", ["🎨", "🖌", "🖍", "✏"]),
            ("camera", ["📷", "📸"]),
            ("book", ["📚", "📖", "📕", "📘", "📰"]),
            ("graduationcap", ["🎓", "🏫", "✍"]),
            ("cart", ["🛒", "🛍", "💸", "💰", "💳"]),
            ("airplane", ["✈", "🧳", "🌍", "🌎", "🌏", "🗺"]),
            ("dumbbell", ["🏋", "💪", "🏃", "⚽", "🏀"]),
            ("leaf", ["🌿", "🌱", "🍃", "🦋", "🌸", "🌳"]),
            ("heart", ["❤", "💖", "💕", "🥰", "😍"]),
        ]
        var result: [String: String] = [:]
        for (symbol, names) in groups { for name in names { result[name] = symbol } }
        return result
    }()

    static func zenSymbol(_ icon: String?) -> String? {
        guard let icon = icon?.trimmingCharacters(in: .whitespacesAndNewlines), !icon.isEmpty else { return nil }
        let normalized = String(String.UnicodeScalarView(icon.unicodeScalars.filter { $0.value != 0xFE0F }))
        if let url = URL(string: normalized), url.pathExtension.lowercased() == "svg" {
            return zenSymbols[url.deletingPathExtension().lastPathComponent.lowercased()]
        }
        return zenSymbols[normalized.lowercased()]
    }

    /// What a .jsonlz4 holds, or nil when it isn't one or doesn't unpack to
    /// the size it says.
    static func decode(_ data: Data, limit: Int = limit) -> Data? {
        guard data.count > 12, Array(data.prefix(8)) == magic else { return nil }
        let size = data.dropFirst(8).prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard size > 0, size <= limit else { return nil }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { target -> Int in
            data.withUnsafeBytes { source -> Int in
                guard let to = target.bindMemory(to: UInt8.self).baseAddress,
                      let from = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(to, size, from + 12, data.count - 12, nil, COMPRESSION_LZ4_RAW)
            }
        }
        return written == size ? out : nil
    }

    private static func files(in folder: URL, zen isZen: Bool) -> [URL] {
        let backups = folder.appending(path: "zen-sessions-backup")
        let dated = ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? [])
            .filter { $0.hasPrefix("zen-sessions-") && $0.hasSuffix(".jsonlz4") }.sorted(by: >).prefix(5)
        let zen = ["zen-sessions.jsonlz4", "zen-sessions-backup/clean.jsonlz4", "zen-sessions-backup/recovery.baklz4"]
        let gecko = ["sessionstore-backups/recovery.jsonlz4", "sessionstore.jsonlz4", "sessionstore-backups/recovery.baklz4"]
            .map { folder.appending(path: $0) }.sorted {
                modificationDate($0) > modificationDate($1)
            }
        guard isZen else { return gecko }
        return zen.map { folder.appending(path: $0) } + dated.map { backups.appending(path: $0) } + gecko
    }

    private static func modificationDate(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    static func hasSession(in folder: URL, zen: Bool) -> Bool {
        files(in: folder, zen: zen).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func hasModernZenSession(in folder: URL) -> Bool {
        let backups = folder.appending(path: "zen-sessions-backup")
        let dated = ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? [])
            .filter { $0.hasPrefix("zen-sessions-") && $0.hasSuffix(".jsonlz4") }.sorted(by: >).prefix(5)
        let candidates = [folder.appending(path: "zen-sessions.jsonlz4"), backups.appending(path: "clean.jsonlz4"),
                          backups.appending(path: "recovery.baklz4")] + dated.map { backups.appending(path: $0) }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        return candidates.contains { file in
            guard file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root),
                  let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), info.isRegularFile == true,
                  let size = info.fileSize, size <= limit, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let unpacked = decode(data), let top = (try? JSONSerialization.jsonObject(with: unpacked)) as? [String: Any],
                  let spaces = top["spaces"] as? [Any] else { return false }
            return spaces.compactMap { $0 as? [String: Any] }.contains { !($0["uuid"] as? String ?? "").isEmpty }
        }
    }

    static func read(_ folder: URL, source: ImportSource) throws -> [ImportedData.Space] {
        typealias Object = [String: Any]
        var emptySpaces: [ImportedData.Space] = []
        func flagged(_ value: Any?) -> Bool { value as? Bool == true || value as? String == "true" }
        for file in files(in: folder, zen: source.id == "zen") {
            guard file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"),
                  let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), info.isRegularFile == true,
                  let size = info.fileSize, size <= limit,
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe), let unpacked = decode(data),
                  let top = (try? JSONSerialization.jsonObject(with: unpacked)) as? Object else { continue }
            let modernZen = source.id == "zen" && (file.lastPathComponent == "zen-sessions.jsonlz4"
                || file.deletingLastPathComponent().lastPathComponent == "zen-sessions-backup")
            if modernZen {
                let spaces = (top["spaces"] as? [Any] ?? []).compactMap { $0 as? Object }
                guard spaces.contains(where: { !($0["uuid"] as? String ?? "").isEmpty }) else { continue }
            }
            func normal(_ window: Object) -> Bool {
                !["isPrivate", "isPopup", "isTaskbarTab"].contains { window[$0] as? Bool == true }
            }
            var windows = (top["windows"] as? [Object] ?? [top]).filter(normal)
            if windows.allSatisfy({ ($0["tabs"] as? [Object] ?? []).isEmpty }),
               let closed = (top["_closedWindows"] as? [Object])?.first(where: normal) { windows = [closed] }
            var order: [String] = []
            var spaces: [String: ImportedData.Space] = [:]
            func add(_ id: String, name: String?) {
                guard spaces[id] == nil else { return }
                order.append(id)
                spaces[id] = .init(sourceID: "\(source.id)/\(folder.lastPathComponent)/\(id)", name: name ?? source.name, pinned: [], folders: [], open: [])
            }
            // Older Gecko sessions keep workspace names outside the window.
            let metadata = folder.appending(path: "zen-workspaces.json")
            if source.id == "zen", windows.allSatisfy({ ($0["spaces"] as? [Object] ?? []).isEmpty }),
               metadata.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL == folder.resolvingSymlinksInPath().standardizedFileURL,
               let info = try? metadata.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               info.isRegularFile == true, let size = info.fileSize, size <= 2 << 20,
               let data = try? Data(contentsOf: metadata),
               let legacy = (try? JSONSerialization.jsonObject(with: data)) as? Object {
                for raw in legacy["workspaces"] as? [Object] ?? [] {
                    if let id = raw["uuid"] as? String {
                        add(id, name: raw["name"] as? String)
                        if let theme = raw["theme"] as? Object {
                            spaces[id]?.gradient = zenGradient(theme); spaces[id]?.themeHue = zenHue(theme)
                        }
                        spaces[id]?.symbol = zenSymbol(raw["icon"] as? String)
                    }
                }
            }
            for window in windows {
                for raw in (window["spaces"] as? [Any] ?? []).compactMap({ $0 as? Object }) {
                    if let id = raw["uuid"] as? String, !id.isEmpty {
                        add(id, name: raw["name"] as? String)
                        if source.id == "zen", let theme = raw["theme"] as? Object {
                            spaces[id]?.gradient = zenGradient(theme)
                            spaces[id]?.themeHue = zenHue(theme)
                        }
                        if source.id == "zen" { spaces[id]?.symbol = zenSymbol(raw["icon"] as? String) }
                    }
                }
            }
            var unnamedGroup = 0
            for (index, window) in windows.enumerated() {
                var folders: [String: Object] = [:]
                var placed: [String: Set<String>] = [:]
                var groups: [String: TodayTabGroup] = [:]
                var foldedGroups: Set<String> = []
                for raw in window["groups"] as? [Object] ?? [] {
                    guard let id = raw["id"] as? String, groups[id] == nil,
                          raw["splitView"] as? Bool != true else { continue }
                    let name = (raw["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if name.isEmpty { unnamedGroup += 1 }
                    groups[id] = TodayTabGroup(name: name.isEmpty ? "Group \(unnamedGroup)" : name)
                    if raw["collapsed"] as? Bool == true { foldedGroups.insert(id) }
                }
                for folder in window["folders"] as? [Object] ?? [] {
                    if let id = folder["id"] as? String { folders[id] = folder }
                }
                for tab in window["tabs"] as? [Object] ?? [] {
                    guard !flagged(tab["zenIsGlance"]), !flagged(tab["zenIsEmpty"]),
                          tab["isPrivate"] as? Bool != true else { continue }
                    let history = tab["entries"] as? [Object] ?? []
                    let position = max(1, min(tab["index"] as? Int ?? history.count, history.count))
                    let current = history.isEmpty ? nil : history[position - 1]
                    let essential = flagged(tab["zenEssential"])
                    let pinned = flagged(tab["pinned"]) || essential
                    if source.id == "zen", pinned,
                       let liveItemID = tab["zenLiveFolderItemId"] as? String, !liveItemID.isEmpty { continue }
                    let initial = (tab["_zenPinnedInitialState"] as? Object)?["entry"] as? Object
                    let entry = (pinned ? initial : nil) ?? current
                    guard let raw = entry?["url"] as? String, let url = URL(string: raw),
                          ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil,
                          url.user == nil, url.password == nil else { continue }
                    let fallback = source.id == "zen" ? order.first ?? "default" : "window-\(index + 1)"
                    let workspace = (tab["zenWorkspace"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let requestedID = workspace ?? (tab["attributes"] as? Object)?["zen-workspace-id"] as? String
                    let id = source.id == "zen" && pinned && requestedID.map({ spaces[$0] == nil }) == true
                        ? fallback : requestedID ?? fallback
                    add(id, name: source.id == "zen" || windows.count == 1 ? nil : "\(source.name) · Window \(index + 1)")
                    let title = tab["zenStaticLabel"] as? String ?? entry?["title"] as? String ?? url.host ?? raw
                    if essential {
                        spaces[id]?.favorites.append((title, url))
                    } else if pinned {
                        var chain: [String] = []
                        var seen: Set<String> = []
                        var cursor = tab["groupId"] as? String
                        var live = false
                        while let key = cursor, let folder = folders[key], seen.count < 64, seen.insert(key).inserted {
                            if flagged(folder["isLiveFolder"]) { live = true; break }
                            if !flagged(folder["splitViewGroup"]) { chain.append(key) }
                            cursor = folder["parentId"] as? String
                        }
                        guard !live else { continue }
                        var parent: String?
                        for key in chain.reversed() {
                            if placed[id, default: []].insert(key).inserted {
                                spaces[id]?.folders.append(.init(sourceID: key, name: folders[key]?["name"] as? String ?? "Folder",
                                                                parentID: parent, isExpanded: nil))
                            }
                            parent = key
                        }
                        spaces[id]?.pinned.append(.init(title: title, url: url, folderID: parent))
                    } else {
                        if let groupID = tab["groupId"] as? String, let group = groups[groupID],
                           let position = spaces[id]?.open.count {
                            spaces[id]?.openGroups[position] = group
                            if foldedGroups.contains(groupID) { spaces[id]?.foldedOpenGroupIDs.insert(group.id) }
                        }
                        spaces[id]?.open.append((title, url))
                    }
                }
            }
            let imported = order.compactMap { spaces[$0] }
            if imported.contains(where: { !$0.open.isEmpty || !$0.pinned.isEmpty || !$0.favorites.isEmpty }) { return imported }
            if emptySpaces.isEmpty { emptySpaces = imported }
        }
        if !emptySpaces.isEmpty { return emptySpaces }
        throw ImportError.unreadable("\(source.name) session")
    }
}
