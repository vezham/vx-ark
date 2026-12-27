#if os(macOS)
import AppKit
import BrowserCore
import BrowserEngine
import Testing
import WebKit
@testable import WebKitEngine

@Suite(.serialized)
struct WebsiteDataStoreTests {
    @Test @MainActor func idleUpdateGuardIncludesBackgroundAndPrivatePages() {
        let engine = WebKitEngine()
        let delegate = TestPageDelegate()
        let background = engine.makePage(options: PageOptions(profile: .ephemeral), delegate: delegate)
        let other = engine.makePage(options: PageOptions(profile: .ephemeral), delegate: delegate)
        defer { other.close() }

        background.state.microphone = .muted
        other.state.isPlayingMedia = true
        #expect(engine.livePageActivity.capturing)
        #expect(engine.livePageActivity.playing)

        background.close()
        #expect(!engine.livePageActivity.capturing)
        #expect(engine.livePageActivity.playing)
        other.state.isPlayingMedia = false
        other.state.isPlayingAudio = true
        #expect(engine.livePageActivity.playing)
        other.state.isPlayingAudio = false
        other.state.hasUnsavedInput = true
        #expect(!engine.livePageActivity.playing)
        #expect(engine.livePageActivity.unsavedInput)
        other.state.hasUnsavedInput = false
        #expect(!engine.livePageActivity.unsavedInput)
    }

    @Test @MainActor func savedArchiveSurvivesNavigationAndSessionRestore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("article.html")
        let archive = folder.appendingPathComponent("article.mhtml")
        let after = folder.appendingPathComponent("after.html")
        try "<title>Saved article</title><p>Offline body</p>".write(to: source, atomically: true, encoding: .utf8)
        try "<title>After article</title>".write(to: after, atomically: true, encoding: .utf8)
        let engine = WebKitEngine()
        let delegate = ArchivePageDelegate()
        func waitForPage(_ page: WebKitPage, at url: URL, title: String, line: Int = #line) async throws {
            // The source and its archive share a title. WebKit can briefly stop loading
            // between cancelling the file request and committing the simulated response.
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while ContinuousClock.now < deadline {
                if delegate.finished == url, page.state.url == url,
                   page.webView.title == title, !page.webView.isLoading {
                    delegate.finished = nil
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            let history = page.webView.backForwardList
            let entries = [history.backItem, history.currentItem, history.forwardItem].map { $0?.url.lastPathComponent ?? "nil" }
            throw NSError(domain: "ArchiveNavigationTest", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Line \(line) expected \(url.lastPathComponent), finished \(delegate.finished?.lastPathComponent ?? "nil"), history \(entries), loading \(page.webView.isLoading)"
            ])
        }

        let page = try #require(engine.makePage(options: PageOptions(profile: .ephemeral), delegate: delegate) as? WebKitPage)
        defer { page.close() }
        page.load(source)
        try await waitForPage(page, at: source, title: "Saved article")
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            page.webView.createWebArchiveData { continuation.resume(with: $0) }
        }
        try MHTMLArchive.encode(data).write(to: archive)
        try FileManager.default.removeItem(at: source)
        page.load(archive)
        try await waitForPage(page, at: archive, title: "Saved article")
        page.load(after)
        try await waitForPage(page, at: after, title: "After article")
        page.goBack()
        try await waitForPage(page, at: archive, title: "Saved article")
        let session = try #require(page.sessionState())
        page.close()

        let restored = try #require(engine.makePage(options: PageOptions(profile: .ephemeral, url: archive, sessionState: session),
                                                    delegate: delegate) as? WebKitPage)
        defer { restored.close() }
        try await waitForPage(restored, at: archive, title: "Saved article")
        #expect(restored.webView.backForwardList.backList.map(\.url) == [source])
        #expect(restored.webView.backForwardList.forwardList.map(\.url) == [after])
        restored.goForward()
        try await waitForPage(restored, at: after, title: "After article")
        restored.goBack()
        try await waitForPage(restored, at: archive, title: "Saved article")
        #expect(restored.webView.backForwardList.backList.map(\.url) == [source])
        #expect(restored.webView.backForwardList.forwardList.map(\.url) == [after])
        #expect(try await restored.webView.evaluateJavaScript("document.body.innerText") as? String == "Offline body")
    }

    @Test @MainActor func shortcutReportsArePageScopedAndOneShot() async throws {
        let engine = WebKitEngine()
        let page = try #require(engine.makePage(options: PageOptions(), delegate: TestPageDelegate()) as? WebKitPage)
        defer { page.close() }
        // The observation deadline covers a key on an already loaded page. Start
        // WebKit before arming so process launch time doesn't turn this into a timeout test.
        let web = try #require(page.view as? WKWebView)
        _ = try await web.evaluateJavaScript("true")
        let id = UUID()
        var results: [Bool] = []
        await page.armShortcutObservation(id: id, code: "KeyF", modifiers: 1) { results.append($0) }
        page.shortcutObservationReceived(id: UUID(), claimed: true)
        page.shortcutObservationReceived(id: id, claimed: false)
        page.shortcutObservationReceived(id: id, claimed: true)
        #expect(results == [false])
    }
    @Test @MainActor func cancelledOrReplacedShortcutReportsAreIgnored() async throws {
        let engine = WebKitEngine()
        let page = try #require(engine.makePage(options: PageOptions(), delegate: TestPageDelegate()) as? WebKitPage)
        defer { page.close() }
        let first = UUID(), second = UUID(), third = UUID()
        var results: [Bool] = []
        await page.armShortcutObservation(id: first, code: "KeyF", modifiers: 1) { results.append($0) }
        await page.armShortcutObservation(id: second, code: "KeyF", modifiers: 1) { results.append($0) }
        page.shortcutObservationReceived(id: first, claimed: true)
        page.shortcutObservationReceived(id: second, claimed: false)
        await page.armShortcutObservation(id: third, code: "KeyF", modifiers: 1) { results.append($0) }
        page.cancelShortcutObservation()
        page.shortcutObservationReceived(id: third, claimed: true)
        #expect(results == [false])
    }
    @Test @MainActor func lateShortcutReportsAreIgnored() async throws {
        let engine = WebKitEngine()
        let page = try #require(engine.makePage(options: PageOptions(), delegate: TestPageDelegate()) as? WebKitPage)
        defer { page.close() }
        let id = UUID()
        var delivered = false
        await page.armShortcutObservation(id: id, code: "KeyF", modifiers: 1) { _ in delivered = true }
        try await Task.sleep(for: .milliseconds(600))
        page.shortcutObservationReceived(id: id, claimed: true)
        #expect(!delivered)
    }
    @Test @MainActor func navigationAndCloseInvalidateShortcutReports() async throws {
        let engine = WebKitEngine()
        let page = try #require(engine.makePage(options: PageOptions(), delegate: TestPageDelegate()) as? WebKitPage)
        let web = try #require(page.view as? WKWebView)
        let beforeNavigation = UUID(), beforeClose = UUID()
        var delivered = false
        await page.armShortcutObservation(id: beforeNavigation, code: "KeyF", modifiers: 1) { _ in delivered = true }
        page.webView(web, didStartProvisionalNavigation: nil)
        page.shortcutObservationReceived(id: beforeNavigation, claimed: true)
        await page.armShortcutObservation(id: beforeClose, code: "KeyF", modifiers: 1) { _ in delivered = true }
        page.close()
        page.shortcutObservationReceived(id: beforeClose, claimed: true)
        #expect(!delivered)
    }
    @Test func frameHandoffRequiresRecentMatchingInteractionAndConsumesItOnce() {
        var gesture: FrameHandoffGesture? = .init(time: 10, origin: "https://a.example:443", mainFrame: false)
        #expect(!FrameHandoffGesture.take(&gesture, from: "https://b.example:443", now: 11))
        #expect(!FrameHandoffGesture.take(&gesture, from: nil, now: 11))
        #expect(FrameHandoffGesture.take(&gesture, from: "https://a.example:443", now: 11))
        #expect(!FrameHandoffGesture.take(&gesture, from: "https://a.example:443", now: 11))
        gesture = .init(time: 10, origin: "https://a.example:443", mainFrame: true)
        #expect(!FrameHandoffGesture.take(&gesture, from: "https://b.example:443", now: 16))
        #expect(FrameHandoffGesture.take(&gesture, from: "https://b.example:443", now: 14))
    }
    @Test func extensionPreparationAddsStorageGuardOnlyToIsolatedScripts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ark-ext-\(UUID().uuidString)", directoryHint: .isDirectory)
        let source = root.appending(path: "source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = #"{"manifest_version":3,"name":"Fixture","version":"1","content_scripts":[{"matches":["https://example.com/*"],"js":["isolated.js"]},{"matches":["https://example.com/*"],"world":"MAIN","js":["main.js"]}]}"#
        try Data(manifest.utf8).write(to: source.appending(path: "manifest.json"))
        let prepared = try ExtensionCompat.prepare(source, id: "fixture", in: root.appending(path: "prepared"))
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: prepared.appending(path: "manifest.json"))) as? [String: Any])
        let scripts = try #require(json["content_scripts"] as? [[String: Any]])
        #expect(scripts[0]["js"] as? [String] == [ExtensionCompat.storageGuardFile, "isolated.js"])
        #expect(scripts[1]["js"] as? [String] == ["main.js"])
        #expect(FileManager.default.fileExists(atPath: prepared.appending(path: ExtensionCompat.storageGuardFile).path))
    }
    @Test @MainActor func downloadCanStopAndRestartIndependently() {
        let url = URL(string: "https://example.org/file")!
        let transfer = EngineDownload(filename: "file", sourceURL: url)
        var cancels = 0, retries = 0
        transfer.cancelHandler = { cancels += 1 }
        transfer.retryHandler = { _ in retries += 1 }
        transfer.progress = 0.7
        transfer.bytesReceived = 7
        transfer.totalBytes = 10
        transfer.retry()
        #expect(retries == 0)
        transfer.cancel()
        transfer.cancel()
        #expect(cancels == 1 && transfer.status == .cancelled)
        transfer.retry()
        #expect(retries == 1 && transfer.status == .running)
        #expect(transfer.progress == 0 && transfer.bytesReceived == 0 && transfer.totalBytes == -1)
        transfer.status = .failed("Interrupted")
        #expect(transfer.canRetry)
        transfer.sourceURL = nil
        #expect(!transfer.canRetry)
        transfer.sourceURL = url
        transfer.status = .finished
        transfer.cancel()
        #expect(!transfer.canRetry && transfer.status == .finished)
    }

    @Test @MainActor func stoppingPreservesBytesAndOnlyResumesOnce() {
        let item = EngineDownload(filename: "report", sourceURL: URL(string: "https://example.org/report"))
        var stops = 0, resumes = 0, cancels = 0
        item.bytesReceived = 256
        item.totalBytes = 1024
        item.progress = 0.25
        item.stopHandler = { stops += 1 }
        item.retryHandler = { _ in Issue.record("Resume must not restart from zero") }
        item.stop()
        item.stop()
        item.retry()
        #expect(stops == 1 && item.status == .stopping && item.isActive)
        item.resumeHandler = { _ in resumes += 1 }
        item.status = .stopped
        #expect(item.canResume && !item.canRetry && !item.isActive)
        item.retry()
        item.resume()
        item.resume()
        #expect(resumes == 1 && item.status == .running && item.progress == 0.25 && item.bytesReceived == 256)
        item.status = .failed("Connection lost")
        item.resumeHandler = { _ in resumes += 1 }
        item.cancelHandler = { cancels += 1 }
        #expect(item.canResume && !item.canRetry)
        item.cancel()
        item.cancel()
        item.resume()
        #expect(cancels == 1 && resumes == 1 && !item.canResume && item.status == .cancelled)
    }

    @Test func downloadRestartOnlyAllowsPlainWebGets() {
        var request = URLRequest(url: URL(string: "https://example.org/file")!)
        #expect(DownloadBridge.canRestart(request))
        request.httpMethod = "POST"
        #expect(!DownloadBridge.canRestart(request))
        request.httpMethod = "GET"
        request.httpBody = Data([1])
        #expect(!DownloadBridge.canRestart(request))
        for url in ["file:///tmp/file", "blob:https://example.org/file", "https://user:secret@example.org/file"] {
            #expect(!DownloadBridge.canRestart(URLRequest(url: URL(string: url)!)))
        }
    }

    @Test func downloadDestinationsAvoidReservedNamesAndDirectories() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ark-download-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = DownloadBridge.uniqueDestination(for: "report.pdf", in: directory)
        let second = DownloadBridge.uniqueDestination(for: "report.pdf", in: directory, reserved: [first.standardizedFileURL.path])
        #expect(second.lastPathComponent == "report 2.pdf")
        let escaped = DownloadBridge.uniqueDestination(for: "../report.pdf", in: directory)
        #expect(escaped.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
    }
    @Test func detectsDownloadFolderRefusalsWithoutTreatingNetworkErrorsAsPermissionFailures() {
        let denied = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let wrapped = NSError(domain: "WebKit", code: 1, userInfo: [NSUnderlyingErrorKey: denied])
        #expect(DownloadBridge.folderRefused(wrapped))
        #expect(DownloadBridge.folderRefused(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotCreateFile)))
        #expect(!DownloadBridge.folderRefused(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    }
    @Test @MainActor func configuredPreviewModifierMatchesOnlyItsExactCombination() {
        let engine = WebKitEngine()
        engine.linkPreviewModifier = .option
        #expect(engine.shouldPreviewLink(on: [.option]))
        #expect(!engine.shouldPreviewLink(on: [.option, .command]))
        engine.linkPreviewModifier = .shift
        #expect(engine.shouldPreviewLink(on: [.shift]))
        #expect(!engine.shouldPreviewLink(on: [.shift, .control]))
        engine.linkPreviewModifier = .optionShift
        #expect(engine.shouldPreviewLink(on: [.option, .shift]))
        #expect(!engine.shouldPreviewLink(on: [.option, .shift, .command]))
        engine.linkPreviewModifier = .optionCommand
        #expect(engine.shouldPreviewLink(on: [.option, .command]))
        #expect(!engine.shouldPreviewLink(on: [.option]))
    }

    @Test @available(macOS 15.4, *) func recognizesOnlySecureChromeSignInRedirects() {
        let id = "kbfnbcaeplbcioakkpcpgfkobkghlhen"
        #expect(ExtensionAuth.redirectOwner(URL(string: "https://\(id).chromiumapp.org/?code=x")) == id)
        #expect(ExtensionAuth.redirectOwner(URL(string: "http://\(id).chromiumapp.org/")) == nil)
        #expect(ExtensionAuth.redirectOwner(URL(string: "https://not-an-id.chromiumapp.org/")) == nil)
        #expect(ExtensionAuth.isChromiumAppURL(URL(string: "https://\(id).chromiumapp.org/cb")))
        #expect(ExtensionAuth.isChromiumAppURL(URL(string: "https://chromiumapp.org/cb")))
        #expect(!ExtensionAuth.isChromiumAppURL(URL(string: "https://example.com/")))
    }

    @Test @MainActor func deletingNamedProfileStoreRemovesItsPersistentCookies() async throws {
        let id = UUID()
        let engine = WebKitEngine()
        let cookie = try #require(HTTPCookie(properties: [
            .domain: "example.com", .path: "/", .name: "ark-delete-\(id.uuidString)",
            .value: "fixture", .expires: Date.now.addingTimeInterval(600),
        ]))
        func createPageAndWriteCookie() async throws {
            let page = engine.makePage(options: PageOptions(profile: .named(id)), delegate: TestPageDelegate())
            let webView = try #require(page.view as? WKWebView)
            await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            page.close()
        }
        try await createPageAndWriteCookie()

        await engine.deleteWebsiteDataStore(for: .named(id))
        let recreated = WKWebsiteDataStore(forIdentifier: id)
        let retainedCookie = await recreated.httpCookieStore.allCookies().contains { $0.name == cookie.name }
        #expect(!retainedCookie)
        try? await WKWebsiteDataStore.remove(forIdentifier: id)
    }
}

private final class ArchivePageDelegate: EnginePageDelegate {
    var finished: URL?
    func page(_ page: any EnginePage, didFinish url: URL, title: String) { finished = url }
}

private final class TestPageDelegate: EnginePageDelegate {}
#endif
