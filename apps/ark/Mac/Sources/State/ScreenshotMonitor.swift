import AppKit
import BrowserEngine
import Darwin
import Observation

/// Watches only new macOS screenshots after the user opts in.
@MainActor @Observable
final class ScreenshotMonitor {
    static let preferenceKey = "ark.screenshotsInDownloads"
    private(set) var unavailableFolder: URL?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var rescan = false
    @ObservationIgnored private var watchedFolder: URL?
    @ObservationIgnored private var overrideFolder: URL?
    @ObservationIgnored private weak var library: Library?

    init(library: Library) { self.library = library }

    func watch(_ enabled: Bool, folder override: URL? = nil) {
        generation += 1
        source?.cancel()
        source = nil
        seen = []
        pending = false
        rescan = false
        watchedFolder = nil
        overrideFolder = override
        unavailableFolder = nil
        guard enabled else { return }
        let folder = override ?? Self.location()
        watchedFolder = folder
        let current = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let names = Self.list(folder)
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.begin(folder, names: names, generation: current)
            }
        }
    }

    private func begin(_ folder: URL, names: Set<String>?, generation current: Int) {
        guard let names else { unavailableFolder = folder; return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { unavailableFolder = folder; return }
        seen = names
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        watcher.setEventHandler { [weak self, weak watcher] in
            guard let watcher else { return }
            MainActor.assumeIsolated {
                guard let self, self.generation == current else { return }
                if !watcher.data.intersection([.delete, .rename]).isEmpty {
                    self.watch(true, folder: self.overrideFolder)
                } else { self.scheduleScan(folder, generation: current) }
            }
        }
        watcher.setCancelHandler { close(fd) }
        source = watcher
        watcher.resume()
        // Catch files created after the initial listing but before the watcher started.
        scheduleScan(folder, generation: current)
    }

    /// Check the system's Save To choice when the user returns to Ark.
    func refreshLocationIfChanged() {
        guard UserDefaults.standard.bool(forKey: Self.preferenceKey), overrideFolder == nil,
              let watchedFolder, watchedFolder.standardizedFileURL != Self.location().standardizedFileURL else { return }
        watch(true)
    }

    private func scheduleScan(_ folder: URL, generation current: Int) {
        guard !pending else { rescan = true; return }
        pending = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) { [weak self] in
            let names = Self.list(folder)
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.pending = false
                let needsRescan = self.rescan
                self.rescan = false
                guard let names else { self.unavailableFolder = folder; return }
                self.unavailableFolder = nil
                let added = names.subtracting(self.seen)
                self.seen = names
                for name in added.sorted() {
                    let url = folder.appending(path: name)
                    guard Self.isScreenshot(url), let library = self.library,
                          !library.downloads.contains(where: { $0.fileURL?.standardizedFileURL == url.standardizedFileURL }) else { continue }
                    let item = EngineDownload(filename: name, sourceURL: nil)
                    item.fileURL = url
                    item.progress = 1
                    item.status = .finished
                    library.downloads.insert(item, at: 0)
                }
                if needsRescan { self.scheduleScan(folder, generation: current) }
            }
        }
    }

    nonisolated private static func list(_ folder: URL) -> Set<String>? {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)).map { Set($0.filter { !$0.hasPrefix(".") }) }
    }

    nonisolated private static func location() -> URL {
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop", directoryHint: .isDirectory)
        guard let value = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !value.isEmpty else { return fallback }
        let path = (value as NSString).expandingTildeInPath
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else { return fallback }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    nonisolated private static func isScreenshot(_ url: URL) -> Bool {
        guard ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "pdf", "bmp"].contains(url.pathExtension.lowercased()),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
        let key = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(url.path, key, nil, 0, 0, 0)
        if size > 0 && size < 1024 {
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(url.path, key, $0.baseAddress, size, 0, 0) }
            if read == size, let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSNumber { return value.boolValue }
        }
        let prefixes = ["Screenshot ", "Screen Shot ", "Capture d’écran ", "Capture d'écran ", "Bildschirmfoto ", "Captura de pantalla ", "Schermafbeelding ", "Istantanea schermo ", "Skärmavbild ", "Skjermbilde ", "Skærmbillede ", "Näyttökuva ", "Zrzut ekranu ", "Captura de Tela ", "Captura de ecrã ", "Снимок экрана ", "スクリーンショット ", "截屏", "螢幕快照", "스크린샷 "]
        guard let prefix = prefixes.first(where: url.lastPathComponent.hasPrefix) else { return false }
        let date = url.lastPathComponent.dropFirst(prefix.count).prefix(5)
        return date.count == 5 && date.prefix(4).allSatisfy(\.isNumber) && date.last == "-"
    }
}
