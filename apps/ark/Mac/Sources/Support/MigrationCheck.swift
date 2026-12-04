#if DEBUG
import AppKit
import BrowserCore
import WebKit

/// Debug only: with ARK_MIGRATION_CHECK=seed|verify, checks that leaving the sandbox keeps your
/// data. Build once sandboxed and run `seed`: it opens a page that stores a cookie and local
/// storage, plus a second tab, then quits normally so state saves. Build the same bundle ID
/// unsandboxed and run `verify`: it logs what came across (tabs, extensions, the page's cookie and
/// storage) and, with ARK_MIGRATION_SHOT=<file>, leaves the window up for a screenshot.
@MainActor
struct MigrationCheck {
    let mode: String
    let delegate: AppDelegate

    func run() async {
        var waited = 0.0
        while delegate.browser?.nsWindow == nil, waited < 20 { await pause(0.5); waited += 0.5 }
        guard let browser = delegate.browser else { note("no window"); exit(1) }
        let library = delegate.library
        note("sandboxed=\(AppFolders.isSandboxed) support=\(AppFolders.support.path)")
        if mode == "arc-import" || mode == "arc-relaunch" {
            do { try await arcSession(browser) }
            catch { note("FAIL: " + String(describing: error)); exit(1) }
            NSApp.terminate(nil)
            return
        }
        let page = URL(string: "http://localhost:5173/store.html")!
        if mode == "seed" {
            browser.newTab(url: URL(string: "http://localhost:5173/store.html#seed")!)
            await pause(3)
            browser.newTab(url: URL(string: "http://localhost:5173/")!)
            await pause(3)
            note("seeded: tabs \(library.allTabs.compactMap(\.url?.absoluteString))")
            NSApp.terminate(nil)
            return
        }
        note("tabs: \(library.allTabs.compactMap(\.url?.absoluteString))")
        for f in library.extensionFolders() {
            note("extension \(f.id): \(f.url.path) exists=\(FileManager.default.fileExists(atPath: f.url.path))")
        }
        if let tab = library.allTabs.first(where: { $0.url?.path == page.path }) {
            browser.select(tab)
            browser.controller(for: tab).page.reload()
        } else {
            browser.newTab(url: page)
        }
        await pause(4)
        let all = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        note("cookie store: \(all.count) cookies, localhost: \(all.filter { $0.domain.contains("localhost") }.map { "\($0.name)=\($0.value)" })")
        let result = try? await browser.currentController?.page.evaluate(
            "return document.cookie + ' | ' + localStorage.getItem('k')", inWorld: "page")
        note("page sees: \(result.map { "\($0)" } ?? "nothing")")
        if let shot = ProcessInfo.processInfo.environment["ARK_MIGRATION_SHOT"], let window = browser.nsWindow {
            try? "\(window.windowNumber)".write(toFile: shot, atomically: true, encoding: .utf8)
            await pause(4)
        }
        NSApp.terminate(nil)
    }

    private struct CheckFailure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    private func arcSession(_ browser: Browser) async throws {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier?.hasPrefix("app.vezham.ark.qa.migration.") == true,
              let root = env["CFFIXED_USER_HOME"], let address = env["ARK_MIGRATION_BASE"],
              let base = URL(string: address), base.host == "127.0.0.1",
              AppFolders.support.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: root).resolvingSymlinksInPath().path + "/") else {
            throw CheckFailure("Expected dedicated QA preference domain, disposable home and loopback fixture")
        }
        let library = browser.library
        let home = URL(fileURLWithPath: root, isDirectory: true)
        let manifest = home.appending(path: "expected-session.json")
        if mode == "arc-import" {
            let file = home.appending(path: "StorableSidebar.json")
            let fixture = """
            {"sidebar":{"containers":[{"spaces":[{"id":"qa-space","title":"Migration QA",
                "profile":{"custom":{"directoryBasename":"QA"}},"containerIDs":["pinned","pins","unpinned","today"]}],
                "topAppsContainerIDs":[{"custom":{"directoryBasename":"QA"}},"favorites"],"items":[
                {"id":"pins","childrenIds":["research"]},{"id":"today","childrenIds":["first","second"]},
                {"id":"favorites","childrenIds":["favorite"]},
                {"id":"research","title":"Research","isExpanded":true,"data":{"list":{}},"childrenIds":["references"]},
                {"id":"references","title":"References","isExpanded":true,"data":{"list":{}},"childrenIds":["pinned-split"]},
                {"id":"pinned-split","childrenIds":["reference","p2","p3","p4"],"data":{"splitView":{"layoutOrientation":"horizontal","focusItemID":"p3","itemWidthFactors":["reference",2,"p2",1,"p3",1,"p4",1]}}},
                {"id":"p2","data":{"tab":{"savedURL":"\(base.appending(path: "reference").absoluteString)"}}},
                {"id":"p3","data":{"tab":{"savedURL":"\(base.appending(path: "third").absoluteString)"}}},
                {"id":"p4","data":{"tab":{"savedURL":"\(base.appending(path: "fourth").absoluteString)"}}},
                {"id":"reference","data":{"tab":{"savedURL":"\(base.appending(path: "reference").absoluteString)"}}},
                {"id":"first","data":{"tab":{"savedURL":"\(base.appending(path: "first").absoluteString)"}}},
                {"id":"second","data":{"tab":{"savedURL":"\(base.appending(path: "second").absoluteString)"}}},
                {"id":"favorite","data":{"tab":{"savedURL":"\(base.appending(path: "favorite").absoluteString)"}}}
            ]}]}}
            """
            try Data(fixture.utf8).write(to: file, options: .withoutOverwriting)
            let collection = try BrowserImport.arcSidebar(file: file)
            var data = ImportedData()
            data.spaces = collection.spaces
            data.arcFavoritesByProfile = collection.favoritesByProfile
            var options = ImportOptions()
            options.importBookmarks = false
            options.history = false
            let source = ImportSource(id: "arc", name: "Arc", kind: .chromium(dataDir: home), profiles: [])
            let result = await library.land(data, from: source, options: options)
            guard result.spaces == 1, result.favourites == 1, result.tabs == 6,
                  let space = library.regularSpaces.first(where: { $0.name == "Migration QA" }),
                  space.pinFolders.map({ space.pinFolderName($0) }) == ["Research", "Research / References"],
                  space.pinned.count == 4, let importedSplit = browser.split(containing: space.pinned[0].id, in: space),
                  importedSplit.focused == space.pinned[2].id, let pin = space.pinned.first(where: { $0.id == importedSplit.focused }), pin.pinFolderID == space.pinFolders.last?.id,
                  let today = space.today.first, let other = space.today.last, today !== other else {
                throw CheckFailure("Imported Space, nested pin, Today tabs or Favorite")
            }
            browser.selectSpace(space)
            guard let profile = space.websiteProfileID, let favorite = browser.favorites.first(where: { $0.url == base.appending(path: "favorite") }) else {
                throw CheckFailure("Imported profile or Favorite")
            }
            browser.selectAdjacentWebsiteProfile(1)
            guard browser.currentSpace.websiteProfileID != profile,
                  !browser.favorites.contains(where: { $0.id == favorite.id }) else { throw CheckFailure("Switch away from imported profile") }
            browser.selectAdjacentWebsiteProfile(-1)
            guard browser.currentSpace === space else { throw CheckFailure("Switch back to imported profile") }
            browser.open(favorite)
            guard browser.currentTab?.favoriteID == favorite.id else { throw CheckFailure("Open Favorite") }
            browser.select(pin)
            let peek = base.appending(path: "peek")
            browser.openGlance(peek, profile: library.browsingProfile(in: space), source: pin)
            var loadedPeek = false
            for _ in 0..<80 {
                if let title = try? await browser.glance?.page.evaluate("return document.title", inWorld: "page") as? String,
                   title == "peek" { loadedPeek = true; break }
                await pause(0.1)
            }
            guard loadedPeek, browser.glance?.url == peek else { throw CheckFailure("Peek failed to load") }
            if let glance = browser.glance {
                for allow in [false, true] {
                    let request = Task { await glance.page(glance.page, requestPermission: .screen, host: "127.0.0.1") }
                    for _ in 0..<40 where browser.activePrompt == nil { await pause(0.05) }
                    guard let prompt = browser.activePrompt, prompt.tabID == glance.id,
                          prompt.kind == .permission(.screen, host: "127.0.0.1") else {
                        throw CheckFailure("Missing Peek screen-sharing prompt")
                    }
                    browser.answer(allow ? .ok : .cancel)
                    guard await request.value == allow, glance.screenCaptureGranted == allow else {
                        throw CheckFailure("Incorrect Peek screen-sharing decision")
                    }
                }
                note("Peek routed Deny and Allow to the preview that requested screen sharing")
            }
            browser.dismissGlance()
            guard browser.glance == nil, browser.currentTab === pin else { throw CheckFailure("Peek dismissal") }
            guard browser.close(other), let archived = browser.archive.first(where: { $0.id == other.id }) else { throw CheckFailure("Archive Today tab") }
            browser.restoreFromArchive(archived)
            guard browser.currentTab === other, !browser.archive.contains(where: { $0.id == other.id }) else { throw CheckFailure("Restore archived tab") }
            browser.openSidebarSelectionInSplit([today, other])
            browser.focusSplitPane(today)
            guard browser.activeSplit?.tabs == [today.id, other.id], browser.currentTab === today else { throw CheckFailure("Focused split") }
        }
        for candidate in library.windowsByAge {
            note("Window state: current=\(candidate === browser) key=\(candidate.nsWindow?.isKeyWindow == true) space=\(candidate.currentSpace.name) savedGroups=\(candidate.splitBySpace.count) split=\(candidate.activeSplit != nil) tab=\(candidate.currentTab?.url?.path ?? "-")")
        }
        let space = browser.currentSpace
        guard space.name == "Migration QA", let profile = space.websiteProfileID,
              let favorite = browser.favorites.first(where: { $0.url == base.appending(path: "favorite") }),
              let active = browser.currentTab, let split = browser.activeSplit else {
            throw CheckFailure("Missing active Space, profile, Favorite, focused tab or split on " + mode)
        }
        guard space.pinned.count == 4, let pinnedGroup = browser.split(containing: space.pinned[0].id, in: space),
              pinnedGroup.tabs == space.pinned.map(\.id), pinnedGroup.focused == space.pinned[2].id,
              pinnedGroup.layout.dimensions == (3, 2),
              space.pinned.allSatisfy({ $0.pinFolderID == space.pinFolders.last?.id }) else {
            throw CheckFailure("Imported folder split lost order, focus, grouping or folder membership")
        }
        let state: [String: [String]] = [
            "pinned split": pinnedGroup.tabs.map(\.uuidString) + [pinnedGroup.focused.uuidString],
            "space/profile/favorite": [space.id.uuidString, profile.uuidString, favorite.id.uuidString],
            "folders": space.pinFolders.map { "\($0.id) \(space.pinFolderName($0)) \($0.isCollapsed)" },
            "pins": space.pinned.map { "\($0.id) \($0.pinFolderID?.uuidString ?? "-") \($0.url?.absoluteString ?? "-")" },
            "today": space.today.map { "\($0.id) \($0.url?.absoluteString ?? "-") \($0.favoriteID?.uuidString ?? "-")" },
            "visible today": browser.visibleSidebarTodayTabs(in: space).map { $0.id.uuidString },
            "split/focus": split.tabs.map(\.uuidString) + [active.id.uuidString],
            "archive": browser.archive.map { $0.id.uuidString }
        ]
        if mode == "arc-import" {
            try JSONEncoder().encode(state).write(to: manifest)
            note("PASS: Arc import, profile switch, Favorite, nested pin, Peek, archive/restore and focused split before quit")
        } else {
            let expected = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: manifest))
            for key in expected.keys.sorted() where expected[key] != state[key] {
                throw CheckFailure("Restored " + key + " expected " + String(describing: expected[key]) + " got " + String(describing: state[key]))
            }
            guard let url = active.url else { throw CheckFailure("Restored page has no URL") }
            for _ in 0..<80 {
                if let title = try? await browser.currentController?.page.evaluate("return document.title", inWorld: "page") as? String,
                   title == url.lastPathComponent {
                    note("PASS: New process restored matching identities, sidebar order, profile, Favorite, folders, archive, split and live focused page")
                    return
                }
                await pause(0.1)
            }
            throw CheckFailure("Restored focused page did not load")
        }
    }

    private func note(_ line: String) { FileHandle.standardError.write(Data("[migration-check] \(line)\n".utf8)) }
    private func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
}
#endif
