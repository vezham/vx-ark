#if os(macOS)
import AppKit
import WebKit
import UserNotifications
import BrowserEngine
import IOKit.pwr_mgt
import CoreGraphics
import CoreFoundation
import CryptoKit

/// Chrome APIs WebKit doesn't have, done for real by Ark: the compat script's stand-ins send
/// native messages to these names, answered in-process.
///
/// - `ark.notifications`: `chrome.notifications` as macOS notifications.
/// - `ark.sidepanel`: `chrome.sidePanel.open` and `setPanelBehavior` show the extension's page in
///   Ark's right panel.
/// - `ark.downloads`: `chrome.downloads.download` saves through the app's Downloads list.
@available(macOS 15.4, *)
@MainActor
enum ExtensionBridges {
    static let notifications = "ark.notifications"
    static let sidePanel = "ark.sidepanel"
    static let downloads = "ark.downloads"
    static let power = "ark.power"
    static let search = "ark.search"
    static let idle = "ark.idle"
    static let fonts = "ark.fontSettings"
    static let cpu = "ark.system.cpu"
    static let memory = "ark.system.memory"
    static let display = "ark.system.display"
    static let storage = "ark.system.storage"
    static let sessions = "ark.sessions"
    static let topSites = "ark.topSites"
    static let history = "ark.history"
    static let bookmarks = "ark.bookmarks"
    static let browsingData = "ark.browsingData"
    static let readingList = "ark.readingList"
    static let names: Set<String> = [notifications, sidePanel, downloads, power, search, idle, fonts, cpu, memory, display, storage, sessions, topSites, history, bookmarks, browsingData, readingList]

    static func handle(_ name: String, message: Any, extensionID: String, displayName: String, baseURL: URL? = nil,
                       defaultPanelPath: String? = nil, panelState: PanelState, host: (any EngineExtensionHost)?, reply: @escaping (Any?, (any Error)?) -> Void) {
        let body = message as? [String: Any] ?? [:]
        switch name {
        case notifications: notify(body, extensionID: extensionID, from: displayName, reply: reply)
        case sidePanel: panel(body, extensionID: extensionID, baseURL: baseURL, defaultPath: defaultPanelPath, state: panelState, host: host, reply: reply)
        case downloads: download(body, extensionID: extensionID, host: host, reply: reply)
        case power: powerRequest(body, extensionID: extensionID, displayName: displayName, reply: reply)
        case readingList:
            guard let action = body["action"] as? String, ["query", "add", "update", "remove"].contains(action),
                  let result = host?.extensionReadingList(action: action, query: body["query"] as? [String: Any] ?? [:]) else {
                reply(nil, error("Reading list request is invalid or unavailable")); return
            }
            reply(result, nil)
        case browsingData:
            let supported: Set<String> = ["cache", "cacheStorage", "appcache", "cookies", "localStorage", "indexedDB", "serviceWorkers", "webSQL", "fileSystems", "history"]
            let action = body["action"] as? String ?? ""
            if action == "settings" {
                let permitted = Dictionary(uniqueKeysWithValues: supported.map { ($0, true) })
                reply(["options": ["since": 0], "dataToRemove": [:], "dataRemovalPermitted": permitted], nil)
                return
            }
            guard action == "remove", let host,
                  let options = body["options"] as? [String: Any], let requested = body["data"] as? [String: Any],
                  options.keys.allSatisfy({ ["since", "originTypes"].contains($0) }),
                  requested.values.allSatisfy({ $0 is Bool }) else { reply(nil, error("Unsupported browsing data request")); return }
            if let originTypes = options["originTypes"] as? [String: Bool] {
                guard originTypes.allSatisfy({ $0.key == "unprotectedWeb" || !$0.value }), originTypes["unprotectedWeb"] == true else {
                    reply(nil, error("Unsupported origin type")); return
                }
            } else if options["originTypes"] != nil { reply(nil, error("Invalid origin types")); return }
            let selected = Set(requested.compactMap { ($0.value as? Bool) == true ? $0.key : nil })
            guard selected.isSubset(of: supported), options["since"] == nil || options["since"] is NSNumber else {
                reply(nil, error("Unsupported browsing data type or time")); return
            }
            let number = options["since"] as? NSNumber
            guard number.map({ CFGetTypeID($0) != CFBooleanGetTypeID() }) ?? true else { reply(nil, error("Invalid browsing data time")); return }
            let milliseconds = number?.doubleValue ?? 0
            guard milliseconds.isFinite, milliseconds >= 0, milliseconds <= 253_402_300_799_000 else {
                reply(nil, error("Invalid browsing data time")); return
            }
            Task { @MainActor in
                if await host.removeExtensionBrowsingData(types: selected, since: Date(timeIntervalSince1970: milliseconds / 1000)) { reply(true, nil) }
                else { reply(nil, error("An ordinary browser window is required")) }
            }
        case bookmarks:
            guard let action = body["action"] as? String,
                  ["getTree", "getSubTree", "getChildren", "get", "getRecent", "search", "create", "update", "move", "remove", "removeTree"].contains(action),
                  let result = host?.extensionBookmarks(action: action, query: body["query"] as? [String: Any] ?? [:]) else {
                reply(nil, error("Bookmark query is invalid or no ordinary browser window is available")); return
            }
            reply(result, nil)
        case topSites:
            guard let host else { reply(nil, error("No browser window is available")); return }
            Task { @MainActor in
                let sites = await host.extensionTopSites()
                reply(sites.map { ["url": $0.url.absoluteString, "title": $0.title] }, nil)
            }
        case history:
            guard let host else { reply(nil, error("No browser window is available")); return }
            let action = body["action"] as? String ?? ""
            let query = body["query"] as? [String: Any] ?? [:]
            if ["add", "deleteURL", "deleteRange", "deleteAll"].contains(action) {
                let mutation: EngineHistoryMutation
                switch action {
                case "add", "deleteURL":
                    guard let value = query["url"] as? String, value.count <= 8192,
                          let parts = URLComponents(string: value), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                          parts.host != nil, parts.user == nil, parts.password == nil, let url = parts.url else {
                        reply(nil, error("Invalid history URL")); return
                    }
                    mutation = action == "add" ? .add(url) : .removeURL(url)
                case "deleteRange":
                    guard let start = query["startTime"] as? Double, let end = query["endTime"] as? Double,
                          start.isFinite, end.isFinite, start <= end else { reply(nil, error("Invalid history range")); return }
                    mutation = .removeRange(Date(timeIntervalSince1970: start / 1000), Date(timeIntervalSince1970: end / 1000))
                default: mutation = .removeAll
                }
                Task { @MainActor in
                    if await host.mutateExtensionHistory(mutation) { reply(true, nil) }
                    else { reply(nil, error("An ordinary browser window is required")) }
                }
                return
            }
            guard ["search", "visits"].contains(action) else { reply(nil, error("History operation is not supported")); return }
            let text = (action == "visits" ? query["url"] : query["text"]) as? String ?? ""
            let start = (query["startTime"] as? Double) ?? (action == "visits" ? 0 : Date().addingTimeInterval(-86_400).timeIntervalSince1970 * 1000)
            let end = (query["endTime"] as? Double) ?? Date.distantFuture.timeIntervalSince1970 * 1000
            let limit = action == "visits" ? 1000 : ((query["maxResults"] as? Int) ?? 100)
            guard text.count <= 8192, start.isFinite, end.isFinite, start <= end, (0...1000).contains(limit),
                  action != "visits" || !text.isEmpty else { reply(nil, error("Invalid history query")); return }
            Task { @MainActor in
                let entries = await host.extensionHistory(text: text, start: Date(timeIntervalSince1970: start / 1000),
                                                          end: Date(timeIntervalSince1970: end / 1000), limit: limit)
                if action == "visits" {
                    reply(entries.filter { $0.url.absoluteString == text }.map {
                        ["id": $0.url.absoluteString, "visitId": "1", "visitTime": $0.lastVisit.timeIntervalSince1970 * 1000,
                         "referringVisitId": "0", "transition": "link"] as [String: Any]
                    }, nil)
                } else {
                    reply(entries.map {
                        ["id": $0.url.absoluteString, "url": $0.url.absoluteString, "title": $0.title,
                         "lastVisitTime": $0.lastVisit.timeIntervalSince1970 * 1000, "visitCount": $0.visitCount,
                         "typedCount": 0] as [String: Any]
                    }, nil)
                }
            }
        case sessions:
            func record(_ session: EngineClosedSession) -> [String: Any] {
                ["lastModified": Int(session.closedAt.timeIntervalSince1970),
                 "tab": ["sessionId": session.id.uuidString, "url": session.url.absoluteString, "title": session.title,
                         "index": session.index, "windowId": -1, "active": false, "pinned": false,
                         "highlighted": false, "incognito": false, "selected": false, "discarded": false,
                         "autoDiscardable": true, "groupId": -1] as [String: Any]]
            }
            switch body["action"] as? String {
            case "recent":
                let requested = body["maxResults"] as? Int ?? 25
                guard (0...25).contains(requested) else { reply(nil, error("Invalid session limit")); return }
                reply((host?.extensionClosedSessions ?? []).prefix(requested).map(record), nil)
            case "devices": reply([], nil)
            case "restore":
                let rawID = body["id"] as? String
                let id = rawID.flatMap(UUID.init(uuidString:))
                guard (rawID == nil || id != nil), let restored = host?.restoreExtensionSession(id) else {
                    reply(nil, error("Session cannot be restored")); return
                }
                reply(record(restored), nil)
            default: reply(nil, error("Unknown sessions action"))
            }
        case idle:
            guard let threshold = body["seconds"] as? Double, threshold.isFinite, threshold >= 15 else {
                reply(nil, error("Idle detection requires at least 15 seconds")); return
            }
            let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
            let quiet = CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
            reply(locked ? "locked" : (quiet >= threshold ? "idle" : "active"), nil)
        case fonts:
            switch body["action"] as? String {
            case "list": reply(NSFontManager.shared.availableFontFamilies.map { ["fontId": $0, "displayName": $0] }, nil)
            case "font": reply(["fontId": "", "levelOfControl": "not_controllable"], nil)
            case "defaultSize": reply(["pixelSize": 16, "levelOfControl": "not_controllable"], nil)
            case "fixedSize": reply(["pixelSize": 13, "levelOfControl": "not_controllable"], nil)
            case "minimumSize": reply(["pixelSize": 0, "levelOfControl": "not_controllable"], nil)
            default: reply(nil, error("Changing browser font settings is not supported"))
            }
        case cpu:
            #if arch(arm64)
            let architecture = "arm64"
            #else
            let architecture = "x86_64"
            #endif
            var size = 0
            var model = ""
            if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0, size < 4096 {
                var bytes = [CChar](repeating: 0, count: size)
                if sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 { model = String(cString: bytes) }
            }
            reply(["numOfProcessors": ProcessInfo.processInfo.processorCount, "archName": architecture,
                   "modelName": model, "features": [], "processors": [], "temperatures": []] as [String: Any], nil)
        case memory:
            var statistics = vm_statistics64()
            var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &statistics) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
                }
            }
            guard status == KERN_SUCCESS else { reply(nil, error("Memory information is unavailable")); return }
            let capacity = ProcessInfo.processInfo.physicalMemory
            let pageSize = sysconf(_SC_PAGESIZE)
            guard pageSize > 0 else { reply(nil, error("Memory page size is unavailable")); return }
            let reclaimable = (UInt64(statistics.free_count) + UInt64(statistics.inactive_count)) * UInt64(pageSize)
            reply(["capacity": Double(capacity), "availableCapacity": Double(min(capacity, reclaimable))], nil)
        case storage:
            let action = body["action"] as? String ?? "info"
            guard action == "info" || action == "available" else { reply(nil, error("Storage operation is not supported")); return }
            let requestedID = body["id"] as? String
            guard action != "available" || (requestedID.map { !$0.isEmpty && $0.count <= 256 } == true) else {
                reply(nil, error("Invalid storage identifier")); return
            }
            Task {
                let volumes = await Task.detached(priority: .utility) { storageVolumes() }.value
                if action == "info" { reply(volumes.map { $0.info }, nil) }
                else if let volume = volumes.first(where: { $0.id == requestedID }) {
                    reply(["id": volume.id, "availableCapacity": volume.available], nil)
                } else { reply(nil, error("Storage device is unavailable")) }
            }
        case display:
            let mainTop = NSScreen.screens.first?.frame.maxY ?? 0
            func rectangle(_ frame: CGRect) -> [String: Double] {
                ["left": Double(frame.minX), "top": Double(mainTop - frame.maxY), "width": Double(frame.width), "height": Double(frame.height)]
            }
            let screens: [[String: Any]] = NSScreen.screens.compactMap { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
                let id = CGDirectDisplayID(number.uint32Value)
                let physical = CGDisplayScreenSize(id)
                let dpiX = physical.width > 0 ? Double(CGDisplayPixelsWide(id)) * 25.4 / physical.width : 96 * screen.backingScaleFactor
                let dpiY = physical.height > 0 ? Double(CGDisplayPixelsHigh(id)) * 25.4 / physical.height : 96 * screen.backingScaleFactor
                return ["id": String(id), "name": screen.localizedName, "isPrimary": id == CGMainDisplayID(),
                        "isInternal": CGDisplayIsBuiltin(id) != 0, "isEnabled": CGDisplayIsActive(id) != 0,
                        "dpiX": dpiX, "dpiY": dpiY, "rotation": CGDisplayRotation(id),
                        "bounds": rectangle(screen.frame), "workArea": rectangle(screen.visibleFrame)]
            }
            reply(screens, nil)
        case search:
            if body["action"] as? String == "url" {
                guard let text = body["text"] as? String, let url = host?.extensionSearchURL(text) else {
                    reply(nil, error("Invalid search query")); return
                }
                reply(url.absoluteString, nil)
                return
            }
            guard body["tabId"] == nil, let text = body["text"] as? String,
                  host?.searchFromExtension(text, disposition: body["disposition"] as? String ?? "CURRENT_TAB") == true else {
                reply(nil, error("Search requires an ordinary browser window and a supported destination")); return
            }
            reply(true, nil)
        default: reply(nil, error("Unknown bridge \(name)"))
        }
    }

    // MARK: Power

    private static var powerAssertions: [String: IOPMAssertionID] = [:]

    static func releasePower(for extensionID: String) {
        if let id = powerAssertions.removeValue(forKey: extensionID) { IOPMAssertionRelease(id) }
    }

    private static func powerRequest(_ body: [String: Any], extensionID: String, displayName: String,
                                     reply: @escaping (Any?, (any Error)?) -> Void) {
        switch body["action"] as? String {
        case "request":
            guard let level = body["level"] as? String, ["system", "display"].contains(level) else {
                reply(nil, error("Invalid power level")); return
            }
            let kind = (level == "display" ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(kind, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Ark extension: \(displayName)" as CFString, &id)
            guard result == kIOReturnSuccess else { reply(nil, error("Couldn’t keep the Mac awake")); return }
            releasePower(for: extensionID)
            powerAssertions[extensionID] = id
            reply(true, nil)
        case "release":
            releasePower(for: extensionID)
            reply(true, nil)
        case "activity":
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionDeclareUserActivity("Ark extension: \(displayName)" as CFString, kIOPMUserActiveLocal, &id)
            result == kIOReturnSuccess ? reply(true, nil) : reply(nil, error("Couldn’t report activity"))
        default: reply(nil, error("Unknown power action"))
        }
    }

    // MARK: Notifications

    private static var asked = false

    private static func notify(_ body: [String: Any], extensionID: String, from name: String, reply: @escaping (Any?, (any Error)?) -> Void) {
        let prefix = "\(extensionID)|"
        let id = prefix + (body["id"] as? String ?? UUID().uuidString)
        let center = UNUserNotificationCenter.current()
        switch body["action"] as? String {
        case "permission":
            Task { @MainActor in
                let settings = await center.notificationSettings()
                let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                reply(allowed ? "granted" : "denied", nil)
            }
        case "clear":
            Task { @MainActor in
                let delivered = await center.deliveredNotifications()
                let pending = await center.pendingNotificationRequests()
                let existed = delivered.contains { $0.request.identifier == id }
                    || pending.contains { $0.identifier == id }
                center.removeDeliveredNotifications(withIdentifiers: [id])
                center.removePendingNotificationRequests(withIdentifiers: [id])
                reply(existed, nil)
            }
        case "getAll":
            Task { @MainActor in
                let delivered = await center.deliveredNotifications()
                let pending = await center.pendingNotificationRequests()
                var result: [String: Bool] = [:]
                for identifier in delivered.map(\.request.identifier) + pending.map(\.identifier) where identifier.hasPrefix(prefix) {
                    result[String(identifier.dropFirst(prefix.count))] = true
                }
                reply(result, nil)
            }
        case "update":
            Task { @MainActor in
                let delivered = await center.deliveredNotifications()
                let pending = await center.pendingNotificationRequests()
                guard let request = delivered.first(where: { $0.request.identifier == id })?.request
                    ?? pending.first(where: { $0.identifier == id }),
                    let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
                    reply(false, nil)
                    return
                }
                if let title = body["title"] as? String { content.title = title.isEmpty ? name : title }
                if let message = body["message"] as? String { content.body = message }
                content.subtitle = content.title == name ? "" : name
                do {
                    try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: request.trigger))
                    reply(true, nil)
                } catch { reply(nil, error) }
            }
        case "create":
            let content = UNMutableNotificationContent()
            content.title = (body["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name
            content.body = body["message"] as? String ?? ""
            content.subtitle = content.title == name ? "" : name
            content.userInfo = ["arkExtension": extensionID, "arkExtensionNotification": body["id"] as? String ?? ""]
            let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
            Task { @MainActor in
                if !asked {
                    asked = true
                    _ = try? await center.requestAuthorization(options: [.alert, .sound])
                }
                do {
                    try await center.add(request)
                    reply(true, nil)
                } catch {
                    reply(nil, error)
                }
            }
        default:
            reply(nil, error("Unknown notifications action"))
        }
    }

    // MARK: Side panel

    static func opensPanelOnAction(_ extensionID: String) -> Bool {
        UserDefaults.standard.bool(forKey: "sidePanelOnAction." + extensionID)
    }

    struct PanelOptions {
        var path: URL?
        var requestedPath: String?
        var enabled = true
    }
    final class PanelState { var options: [String: PanelOptions] = [:] }

    private static func panel(_ body: [String: Any], extensionID: String, baseURL: URL?, defaultPath: String?, state: PanelState, host: (any EngineExtensionHost)?,
                              reply: @escaping (Any?, (any Error)?) -> Void) {
        switch body["action"] as? String {
        case "options":
            var options = state.options[extensionID] ?? PanelOptions(path: nil)
            if let path = body["path"] as? String {
                guard let baseURL, baseURL.scheme != nil, baseURL.host != nil,
                      let url = WebKitExtensions.extensionPage(path, relativeTo: baseURL),
                      url.scheme?.lowercased() == baseURL.scheme?.lowercased(),
                      url.host?.lowercased() == baseURL.host?.lowercased(), url.port == baseURL.port,
                      url.user == nil, url.password == nil else {
                    reply(nil, error("The side panel path must be inside the extension"))
                    return
                }
                options.path = url
                options.requestedPath = path
            }
            if let enabled = body["enabled"] as? Bool { options.enabled = enabled }
            state.options[extensionID] = options
            reply(true, nil)
        case "open":
            let options = state.options[extensionID]
            let shown = options?.enabled != false && (host?.showExtensionPanel(extensionID: extensionID, pageURL: options?.path) ?? false)
            shown ? reply(true, nil) : reply(nil, error("This extension has no side panel"))
        case "getOptions":
            let options = state.options[extensionID]
            reply(["enabled": options?.enabled ?? true, "path": options?.requestedPath ?? defaultPath ?? ""], nil)
        case "contexts":
            reply((host?.openExtensionPanels(extensionID: extensionID) ?? []).map(\.absoluteString), nil)
        case "behavior":
            UserDefaults.standard.set(body["openPanelOnActionClick"] as? Bool ?? false, forKey: "sidePanelOnAction." + extensionID)
            reply(true, nil)
        case "getBehavior":
            reply(["openPanelOnActionClick": opensPanelOnAction(extensionID)], nil)
        default:
            reply(nil, error("Unknown sidePanel action"))
        }
    }

    // MARK: Downloads

    private static var nextDownloadID = 1
    private struct ExtensionDownload {
        let extensionID: String
        let item: EngineDownload
    }
    private static var extensionDownloads: [Int: ExtensionDownload] = [:]
    private static var downloadIDs: [UUID: Int] = [:]

    private static func downloadID(for item: EngineDownload) -> Int {
        if let id = downloadIDs[item.id] { return id }
        nextDownloadID += 1
        downloadIDs[item.id] = nextDownloadID
        return nextDownloadID
    }

    private static func download(_ body: [String: Any], extensionID: String, host: (any EngineExtensionHost)?,
                                 reply: @escaping (Any?, (any Error)?) -> Void) {
        switch body["action"] as? String {
        case "search":
            let query = body["query"] as? [String: Any] ?? [:]
            guard Set(query.keys).isSubset(of: ["id", "state", "query", "limit"]) else {
                reply(nil, error("This downloads.search filter is not supported yet"))
                return
            }
            var found = (host?.extensionDownloadItems ?? []).map { (key: Self.downloadID(for: $0), item: $0) }.filter { id, item in
                if let wanted = query["id"] as? Int, wanted != id { return false }
                if let state = query["state"] as? String, state != downloadState(item) { return false }
                let text = "\(item.filename) \(extensionDownloadURL(item))".lowercased()
                if let terms = query["query"] as? [String], !terms.allSatisfy({ text.contains($0.lowercased()) }) { return false }
                return true
            }.sorted { $0.key > $1.key }
            if let limit = query["limit"] as? Int, limit > 0 { found = Array(found.prefix(limit)) }
            reply(found.map { id, item -> [String: Any] in
                let state = downloadState(item)
                return ["id": id, "url": extensionDownloadURL(item), "finalUrl": extensionDownloadURL(item.finalURL ?? item.sourceURL),
                        "mime": item.mimeType ?? "", "filename": item.fileURL?.path ?? item.filename,
                        "startTime": ISO8601DateFormatter().string(from: item.startedAt), "state": state,
                        "paused": item.status == .stopped, "canResume": item.canResume, "bytesReceived": item.bytesReceived, "totalBytes": item.totalBytes,
                        "fileSize": item.fileSize, "exists": item.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false,
                        "danger": "safe", "incognito": false]
            }, nil)
            return
        case "cancel":
            guard let id = body["id"] as? Int, let entry = extensionDownloads[id], entry.extensionID == extensionID,
                  entry.item.status == .running else { reply(nil, error("Download is not active")); return }
            entry.item.cancel()
            reply(true, nil)
            return
        case "show":
            guard let id = body["id"] as? Int,
                  let item = host?.extensionDownloadItems.first(where: { downloadIDs[$0.id] == id }),
                  item.status == .finished, let url = item.fileURL, url.isFileURL,
                  FileManager.default.fileExists(atPath: url.path) else {
                reply(nil, error("Download file is not available")); return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            reply(true, nil)
            return
        case "download": break
        default: reply(nil, error("Unknown downloads action")); return
        }
        guard let raw = body["url"] as? String, let url = URL(string: raw),
              ["http", "https", "data"].contains(url.scheme?.lowercased() ?? "") else {
            reply(nil, error("downloads.download needs an http(s), data: or blob: URL"))
            return
        }
        // WebKit downloads it like a link (cookies, progress, the Downloads list), from the tab in front.
        // Never through a private window: that would use its cookies on the extension's behalf.
        let window = host?.extensionWindows.first { !$0.isPrivate }
        guard let page = window?.activePage as? WebKitPage, let engine = page.engine else {
            reply(nil, error("Open a regular (not private) tab first: Ark downloads through the tab in front"))
            return
        }
        nextDownloadID += 1
        let downloadID = nextDownloadID
        let filename = body["filename"] as? String
        page.webView.startDownload(using: URLRequest(url: url)) { download in
            let item = engine.downloads.adopt(download, from: page, filename: filename)
            downloadIDs[item.id] = downloadID
            extensionDownloads[downloadID] = ExtensionDownload(extensionID: extensionID, item: item)
            item.statusChanged = { [weak engine] old, new in
                let delta: [String: Any] = ["id": downloadID, "state": ["previous": downloadState(old), "current": downloadState(new)]]
                if #available(macOS 15.4, *) { engine?.webExtensions?.downloadEvent(extensionID: extensionID, kind: "changed", detail: delta) }
            }
            let detail: [String: Any] = ["id": downloadID, "url": extensionDownloadURL(item), "filename": item.filename,
                                         "startTime": ISO8601DateFormatter().string(from: item.startedAt), "state": downloadState(item),
                                         "paused": false, "canResume": false, "bytesReceived": 0, "totalBytes": -1,
                                         "fileSize": -1, "exists": false, "danger": "safe", "incognito": false]
            if #available(macOS 15.4, *) { engine.webExtensions?.downloadEvent(extensionID: extensionID, kind: "created", detail: detail) }
            reply(downloadID, nil)
        }
    }

    private static func downloadState(_ item: EngineDownload) -> String {
        downloadState(item.status)
    }

    private static func downloadState(_ status: EngineDownload.Status) -> String {
        switch status {
        case .running, .stopping, .stopped: "in_progress"
        case .finished: "complete"
        case .failed, .cancelled: "interrupted"
        }
    }

    private static func extensionDownloadURL(_ item: EngineDownload) -> String {
        extensionDownloadURL(item.sourceURL)
    }

    private static func extensionDownloadURL(_ url: URL?) -> String {
        guard let url else { return "" }
        guard url.scheme?.lowercased() != "data" else { return "data:" }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        components.user = nil
        components.password = nil
        return components.string ?? ""
    }

    struct StorageVolume: Sendable {
        let id: String
        let name: String
        let type: String
        let capacity: Double
        let available: Double
        var info: [String: Any] { ["id": id, "name": name, "type": type, "capacity": capacity] }
    }

    nonisolated static func storageVolumes() -> [StorageVolume] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsRemovableKey,
                                      .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  let capacity = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity else { return nil }
            let digest = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8))
            let id = digest.map { String(format: "%02x", $0) }.joined()
            return StorageVolume(id: id, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                 type: values.volumeIsRemovable.map { $0 ? "removable" : "fixed" } ?? "unknown",
                                 capacity: Double(max(0, capacity)), available: Double(max(0, available)))
        }
    }

    private static func error(_ text: String) -> NSError {
        NSError(domain: "Ark.Extensions", code: 3, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
#endif
