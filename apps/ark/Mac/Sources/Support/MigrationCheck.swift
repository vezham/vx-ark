#if DEBUG
import AppKit
import ScreenCaptureKit
import SwiftUI
import VxOnboarding
import BrowserCore
import WebKit
import WebKitEngine

/// Debug only: with ARK_MIGRATION_CHECK=seed|verify, checks that leaving the sandbox keeps your
/// data. Build once sandboxed and run `seed`: it opens a page that stores a cookie and local
/// storage, plus a second tab, then quits normally so state saves. Build the same bundle ID
/// unsandboxed and run `verify`: it logs what came across (tabs, extensions, the page's cookie and
/// storage) and, with ARK_MIGRATION_SHOT=<file>, leaves the window up for a screenshot.
@MainActor
struct MigrationCheck {
    let mode: String
    let delegate: AppDelegate
    private var reviewSummary: Bool {
        mode == "arc-repeat" && ProcessInfo.processInfo.environment["ARK_MIGRATION_REVIEW"] == "1"
    }

    func run() async {
        var waited = 0.0
        while delegate.browser?.nsWindow == nil, waited < 20 { await pause(0.5); waited += 0.5 }
        guard let browser = delegate.browser else { note("no window"); exit(1) }
        let library = delegate.library
        note("sandboxed=\(AppFolders.isSandboxed) support=\(AppFolders.support.path)")
        if ["review-seed", "review-verify", "arc-full", "arc-custom", "arc-repeat", "arc-changes", "arc-shared", "arc-local-moves", "arc-recovery",
            "arc-site-seed", "arc-site-verify", "arc-import", "arc-relaunch", "mirror-seed", "mirror-restore", "peek-capture"].contains(mode) {
            do { try await arcSession(browser) }
            catch { note("FAIL: " + String(describing: error)); exit(1) }
            if reviewSummary { return }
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

    /// Drive the same import sheet and model against a disposable Arc installation.
    /// Logs only aggregate counts, even when testing a copy of a real sidebar.
    private func checkArcMigration(_ browser: Browser, home: URL) async throws {
        let library = browser.library
        let support = home.appending(path: "Library/Application Support")
        let model = WelcomeImport.shared
        guard !library.syncCoordinator.isConfigured,
              let source = BrowserImport.detect(supportRoot: support).first(where: { $0.isArc }),
              let window = browser.nsWindow else { throw CheckFailure("Isolated Arc source or window missing") }
        let content = ImportSheet(closeWindow: { [weak window] in
            if let window, let sheet = window.attachedSheet { window.endSheet(sheet) }
        })
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: content.environment(library)))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.beginSheet(sheet, completionHandler: nil)
        defer { if !reviewSummary { window.endSheet(sheet) } }
        await pause(0.6)
        model.pick(source)
        for _ in 0..<100 where model.previewing { await pause(0.1) }
        guard let preview = model.arcPreview, !preview.spaces.isEmpty else { throw CheckFailure("Arc preview") }
        if mode == "arc-custom" {
            guard let first = preview.spaces.first(where: { !$0.pinSplits.isEmpty && $0.folders.contains { $0.parentID != nil } }) ?? preview.spaces.first else { throw CheckFailure("No Space to choose") }
            let key = first.profileKey ?? ""
            model.arcOptions = ArcSelection(mode: .custom,
                excludedProfiles: Set(preview.profiles.map { ArcMigration.key($0.folder) }.filter { $0 != key }),
                excludedSpaces: Set(preview.spaces.filter { $0.id != first.id }.map(\.id)), tabs: false, favourites: false,
                bookmarks: false, history: false, archive: false)
        }
        let options = model.arcOptions.resolved
        let input = try await ArcMigration.read(source, selection: options)
        let selected = input.spaces.filter(options.includes)
        let initial = library.regularSpaces.count
        func tabIDs() -> [UUID] {
            library.regularSpaces.flatMap { ($0.pinned + $0.listedToday).map(\.id) }
        }
        func inspectSplits(_ phase: String) throws {
            var groups = 0, panes = 0, full = 0
            for space in library.regularSpaces {
                var grouped = Set<UUID>()
                for pair in browser.splits(in: space) {
                    guard grouped.isDisjoint(with: pair.tabs), browser.splitMembers(of: pair, in: space) != nil else {
                        throw CheckFailure("Duplicate or missing split pane")
                    }
                    grouped.formUnion(pair.tabs)
                    groups += 1
                    panes += pair.tabs.count
                    if pair.tabs.count == TabSplit.maxPanes {
                        let size = pair.layout.dimensions
                        guard size.columns == TabSplit.maxColumns, size.rows == TabSplit.maxRows,
                              let focus = pair.tabs.firstIndex(of: pair.focused) else { throw CheckFailure("Full grid layout") }
                        full += 1
                        note("\(phase) grid=\(size.columns)x\(size.rows) focused pane=\(focus + 1)")
                    }
                }
            }
            note("\(phase) groups=\(groups) panes=\(panes) full grids=\(full)")
        }
        let originalIDs = tabIDs()
        try inspectSplits("Before")
        await pause(0.4)
        func capture(_ name: String) async {
            guard let shot = ProcessInfo.processInfo.environment["ARK_MIGRATION_SHOT"] else { return }
            try? "\(sheet.windowNumber) \(name)".write(toFile: shot, atomically: true, encoding: .utf8)
            await pause(1.5)
        }
        await capture(mode)
        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: sheet.windowNumber, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36),
              sheet.performKeyEquivalent(with: key) else { throw CheckFailure("Import button unavailable") }
        for _ in 0..<300 where model.arcSummary == nil {
            if case .failed = model.phase { throw CheckFailure("Arc import failed") }
            await pause(0.1)
        }
        await pause(0.6)
        await capture(mode + "-summary")
        guard let report = model.arcSummary else { throw CheckFailure("Missing Arc summary") }
        try inspectSplits("After")
        note("Skipped=\(report.skipped) Arc-only=\(report.arcOnly.values.reduce(0, +)) layouts=\(report.layouts.values.reduce(0, +)) merged=\(report.mergedHistory) hidden=\(report.hiddenHistory)")
        for kind in ArcSummary.Kind.allCases {
            for (reason, count) in report[kind].skipReasons { note("\(kind.rawValue) \(count) · \(reason)") }
        }
        for kind in ArcSummary.Kind.allCases {
            let row = report[kind]
            if row.total > 0 { note("\(kind.rawValue) new=\(row.added) updated=\(row.updated) existing=\(row.existing) skipped=\(row.skipped)") }
        }
        let repeated = mode == "arc-repeat"
        let currentIDs = tabIDs()
        guard Set(currentIDs).count == currentIDs.count,
              !repeated || originalIDs == currentIDs else { throw CheckFailure("Duplicate or changed tab identities") }
        note("Unique tabs=\(currentIDs.count) IDs and order unchanged=\(originalIDs == currentIDs)")
        if repeated && (report.changes != 0 || library.regularSpaces.count != initial) {
            throw CheckFailure("Unchanged re-import created or modified items")
        }
        let profiles = UserDefaults.standard.dictionary(forKey: "ark.importedProfileIDs") as? [String: String] ?? [:]
        func owner(_ key: String) -> UUID? { profiles["arc:" + key].flatMap(UUID.init(uuidString:)) }
        let chosen = input.profiles.filter { options.includes(ArcMigration.key($0.folder)) }
        guard report[.profiles].total == chosen.count, report[.spaces].total == selected.count,
              input.warnings.isEmpty else { throw CheckFailure("Profile or Space count or read warning") }
        for profile in chosen {
            let key = ArcMigration.key(profile.folder)
            let id = owner(key)
            guard key.isEmpty || library.settings.websiteProfiles.contains(where: { $0.id == id }) else {
                throw CheckFailure("Missing profile")
            }
            if options.favourites {
                for link in input.sidebar?.favoritesByProfile[key] ?? [] where !library.isFavorite(link.url, profileID: id) {
                    throw CheckFailure("Favourite ownership")
                }
            }
            if let history = input.stores[key]?.history, options.history {
                let store = library.profileHistory.store(for: id)
                let stored = await store.archiveHistory(matching: "", limit: Int.max)
                guard !stored.isEmpty || history.isEmpty else { throw CheckFailure("Empty history") }
                let replay = await store.mergeHistorySnapshot(history, allowLocalFiles: true)
                guard replay.added == 0, replay.updated == 0 else { throw CheckFailure("History replay") }
            }
        }
        var matched = [String: Space]()
        for sourceSpace in selected {
            guard let space = library.regularSpaces.first(where: {
                ($0.name == sourceSpace.name || $0.name == sourceSpace.name + " (Arc)") &&
                $0.websiteProfileID == owner(sourceSpace.profileKey ?? "") && !matched.values.map(\.id).contains($0.id)
            }) else { throw CheckFailure("Space profile or name") }
            matched[sourceSpace.id] = space
            guard space.symbol == sourceSpace.symbol, space.gradient == sourceSpace.theme?.gradient,
                  space.themeHue == sourceSpace.theme?.hue, space.themeShade == sourceSpace.theme?.shade,
                  space.appearance == sourceSpace.theme?.appearance else { throw CheckFailure("Space appearance") }
            var folders = [String: UUID]()
            for folder in sourceSpace.folders {
                let parent = folder.parentID.flatMap { folders[$0] }
                guard let dest = space.pinFolders.first(where: { $0.name == folder.name && $0.parentID == parent &&
                    !folders.values.contains($0.id) && $0.icon == folder.icon && $0.isCollapsed == (folder.isExpanded == false) })
                else { throw CheckFailure("Nested folder, icon or expansion state") }
                folders[folder.id] = dest.id
            }
            guard space.pinned.count == sourceSpace.pins.count, space.listedToday.count == (options.tabs ? sourceSpace.tabs.count : 0) else {
                throw CheckFailure("Pin or Today count")
            }
            for (pin, link) in zip(space.pinned, sourceSpace.pins) {
                guard pin.pinnedHomeURL == link.url, pin.pinFolderID == link.folderID.flatMap({ folders[$0] }),
                      pin.customTitle == link.customTitle else { throw CheckFailure("Pin address, rename or folder") }
            }
            if options.tabs && space.listedToday.compactMap(\.url) != sourceSpace.tabs.map(\.url) { throw CheckFailure("Today order") }
            let expected = sourceSpace.pinSplits.compactMap { TabSplit(importing: $0, from: space.pinned) } +
                sourceSpace.tabSplits.compactMap { TabSplit(importing: $0, from: space.listedToday) }
            let actual = browser.splits(in: space)
            guard actual.count == expected.count, expected.allSatisfy({ split in
                actual.contains { $0.layout == split.layout && $0.focused == split.focused }
            }) else { throw CheckFailure("Split membership, weights or focus") }
        }
        if let archive = input.archive {
            let keys = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0.profileKey ?? "") })
            var verified = Set<UUID>()
            for entry in archive.entries.prefix(TabArchiveInfo.limit) {
                let profile = entry.owner.profile(in: keys)
                let space = entry.spaceID.flatMap { matched[$0] }
                guard let tab = library.archive.first(where: {
                    !verified.contains($0.id) && $0.url == entry.url && $0.archiveInfo?.date == entry.date &&
                    $0.archiveInfo?.spaceID == space?.id && $0.websiteSessionProfileID == profile.flatMap(owner) &&
                    $0.archiveInfo?.automatic == entry.automatic && $0.archiveInfo?.origin == entry.origin &&
                    $0.archiveInfo?.needsProfile == (profile == nil)
                }) else { throw CheckFailure("Archive attribution, origin or timestamp") }
                verified.insert(tab.id)
            }
            guard verified.count == library.archive.count else { throw CheckFailure("Duplicate archive records") }
            let initialSpace = browser.currentSpace
            var little = 0, normal = 0
            for profile in chosen {
                let id = owner(ArcMigration.key(profile.folder))
                guard let target = library.regularSpaces.first(where: { $0.websiteProfileID == id }) else { continue }
                browser.selectSpace(target)
                let visible = ArchiveEvent.timeline(in: browser, visits: [], filter: .all)
                let filtered = ArchiveEvent.timeline(in: browser, visits: [], filter: .all, littleArk: true)
                let expected = library.archive.filter { $0.websiteSessionProfileID == id && $0.archiveInfo?.needsProfile != true }
                guard Set(visible.map(\.id)) == Set(expected.map { ArchiveEvent.ID.tab($0.id) }),
                      Set(filtered.map(\.id)) == Set(expected.filter { $0.archiveInfo?.origin == .littleArk }.map { ArchiveEvent.ID.tab($0.id) })
                else { throw CheckFailure("Profile or Little Ark filter") }
                little += filtered.count
                normal += visible.count
            }
            browser.selectSpace(initialSpace)
            let unknown = ArchiveEvent.timeline(in: browser, visits: [], filter: .all, unassigned: true)
            guard unknown.count == library.archive.filter({ $0.archiveInfo?.needsProfile == true }).count,
                  library.archivedSpaces.count == archive.sharedSpaces.count else { throw CheckFailure("Unassigned or shared count") }
            note("PASS archive \(verified.count) unique, visible \(normal), Little Ark \(little), unassigned \(unknown.count)")
            for shared in archive.sharedSpaces {
                let source = shared.contents
                guard let item = library.archivedSpaces.first(where: { $0.id == source.id }),
                      let parent = matched[shared.spaceID], item.profileID == parent.websiteProfileID,
                      item.contents.pins.map(\.url) == source.pins.map(\.url), item.contents.tabs.map(\.url) == source.tabs.map(\.url),
                      item.contents.folders.map(\.id) == source.folders.map(\.id), item.date == shared.date
                else { throw CheckFailure("Archived shared Space content") }
                let splits = source.pinSplits.count + source.tabSplits.count
                note("PASS shared Space pins=\(source.pins.count) today=\(source.tabs.count) folders=\(source.folders.count) splits=\(splits)")
                if mode == "arc-shared" {
                    browser.selectSpace(parent)
                    let before = Set(library.regularSpaces.flatMap { $0.allTabs.map(\.id) })
                    let importer = ArcMigrationMerge(into: library, options: ArcSelection())
                    guard let restored = importer.restoreSharedSpace(item, in: browser),
                          restored.websiteProfileID == parent.websiteProfileID,
                          restored.pinned.compactMap(\.pinnedHomeURL) == source.pins.map(\.url),
                          restored.listedToday.compactMap(\.url) == source.tabs.map(\.url),
                          restored.pinFolders.count == source.folders.count, browser.splits(in: restored).count == splits,
                          before.isDisjoint(with: restored.allTabs.map(\.id)),
                          !library.archivedSpaces.contains(where: { $0.id == item.id })
                    else { throw CheckFailure("Shared Space restore") }
                    let repeatResult = await ArcMigrationMerge(into: library, options: options).apply(input)
                    guard repeatResult.changes == 0, !library.archivedSpaces.contains(where: { $0.id == item.id })
                    else { throw CheckFailure("Restored Space reimported") }
                    note("PASS shared Space restored separately without moving tabs or re-importing it")
                }
            }
        }
        if mode == "arc-custom" {
            guard chosen.count == 1, selected.count == 1, library.regularSpaces.count == initial + 1,
                  library.archive.isEmpty, report[.favourites].total + report[.history].total + report[.tabs].total == 0
            else { throw CheckFailure("Custom selection leaked other data") }
        }
        guard library.saveNow(sync: false) else { throw CheckFailure("Save failed") }
        await library.profileHistory.saveNow()
        note("PASS \(mode) verified profiles, Spaces, appearance, sidebar structure, history and archive selection")
    }

    private func checkArcLocalMoves(_ browser: Browser, base: URL) async throws {
        let library = browser.library
        guard !library.syncCoordinator.isConfigured else { throw CheckFailure("Use a fresh local profile") }
        func snapshot(extended: Bool) throws -> ArcMigration {
            let items = extended ? #""pin","move","pair","new""# : #""pin","move","pair""#
            let fixture = """
            {"sidebar":{"containers":[{"spaces":[{"id":"origin","title":"Local moves QA",
              "profile":{"custom":{"directoryBasename":"QA"}},"containerIDs":["unpinned","today"]}],
              "items":[{"id":"today","childrenIds":[\(items)]},
              {"id":"pin","data":{"tab":{"savedURL":"\(base.appending(path: "pin").absoluteString)"}}},
              {"id":"move","data":{"tab":{"savedURL":"\(base.appending(path: "move").absoluteString)"}}},
              {"id":"pair","childrenIds":["a","b"],"data":{"splitView":{"focusItemID":"b"}}},
              {"id":"a","data":{"tab":{"savedURL":"\(base.appending(path: "a").absoluteString)"}}},
              {"id":"b","data":{"tab":{"savedURL":"\(base.appending(path: "b").absoluteString)"}}},
              {"id":"new","data":{"tab":{"savedURL":"\(base.appending(path: "new").absoluteString)"}}}
            ]}]}}
            """
            var input = ArcMigration(sidebar: try ArcSidebarImport(data: Data(fixture.utf8)))
            let url = base.appending(path: extended ? "second-bookmark" : "first-bookmark")
            var data = ImportedData()
            data.bookmarks = [("Bookmark", url)]
            data.bookmarkTree = [ArkBookmark(title: "Bookmark", url: url)]
            input.stores["QA"] = data
            return input
        }
        func apply(_ input: ArcMigration) async -> ArcSummary {
            await ArcMigrationMerge(into: library, options: ArcSelection()).apply(input)
        }
        let initial = try snapshot(extended: false)
        let report = await apply(initial)
        guard report[.bookmarks].added == 1,
              let space = library.regularSpaces.first(where: { $0.name == "Local moves QA" }),
              let profile = space.websiteProfileID, space.today.count == 4,
              let pair = browser.splits(in: space).first else { throw CheckFailure("Initial local moves fixture") }
        let pin = space.today[0], moved = space.today[1]
        let other = library.addSpace()
        library.moveSingle(pin, before: nil, pinned: true, fallback: space, folderID: nil)
        library.moveSingle(moved, before: nil, pinned: false, fallback: other, folderID: nil)
        moved.url = base.appending(path: "local-only")
        let replay = await apply(initial)
        guard replay.changes == 0, space.pinned.contains(where: { $0 === pin }),
              other.today.first === moved, moved.url == base.appending(path: "local-only"),
              space.today.map(\.id) == pair.tabs, browser.splits(in: space) == [pair] else {
            throw CheckFailure("Re-import undid a local pin, profile move or unrelated split")
        }
        library.assignWebsiteProfile(nil, to: space)
        space.name = "Local name"
        let before = space.allTabs.map(\.id)
        let changed = try snapshot(extended: true)
        let imported = await apply(changed)
        let repeated = await apply(changed)
        let targets = library.bookmarkSpaces(for: profile)
        guard space.websiteProfileID == nil, space.name == "Local name", space.allTabs.map(\.id) == before,
              imported[.spaces].skipped == 1, imported[.bookmarks].added == 1, repeated.changes == 0,
              targets.count == 1, targets.first?.pinned.compactMap(\.url) == [base.appending(path: "second-bookmark")] else {
            throw CheckFailure("Arc imported into a reassigned Space or crossed bookmark profiles")
        }
        note("PASS \(mode) local pin, cross-profile move, split, reassigned Space and bookmark isolation")
    }

    // Test a restored sidebar with no import receipt, then repeat with the
    // rebuilt receipt. Run again after relaunch to cover persistence.
    private func checkArcRecovery(_ library: Library, home: URL) async throws {
        guard !library.syncCoordinator.isConfigured,
              let source = BrowserImport.detect(supportRoot: home.appending(path: "Library/Application Support"))
                .first(where: { $0.isArc }) else { throw CheckFailure("Expected an isolated Arc fixture") }
        let options = ArcSelection()
        let verifyRepair = ProcessInfo.processInfo.environment["ARK_VERIFY_REPAIR"] == "1"
        if verifyRepair {
            guard ArcRepairStartup.repaired else { throw CheckFailure("Expected a successful repair at launch") }
            guard try ArcDuplicateRepair.plan(in: ArcRepairStartup.directory,
                                              preferences: UserDefaults.standard.dictionaryRepresentation(),
                                              stores: []) == nil else { throw CheckFailure("Repair was not idempotent") }
            note("PASS repair and second repair check")
        }
        let input = try await ArcMigration.read(source, selection: options)
        guard !input.spaces.isEmpty else { throw CheckFailure("No source Spaces") }
        func identities() -> [[UUID]] {
            let spaces = library.regularSpaces
            return [library.settings.websiteProfiles.map(\.id), spaces.map(\.id),
                    spaces.flatMap { $0.pinFolders.map(\.id) }, spaces.flatMap { $0.pinned.map(\.id) },
                    spaces.flatMap { $0.listedToday.map(\.id) }, library.archive.map(\.id),
                    library.favoritesByProfile.values.flatMap { $0.map(\.id) }]
        }
        // A formerly full archive may have room for previously skipped
        // closures. Check those independently, then require two stable passes.
        if verifyRepair {
            let before = identities()
            let oldIDs = Set(library.archive.map(\.id))
            let oldURLs = Set(library.archive.compactMap(\.url))
            let report = await ArcMigrationMerge(into: library, options: options).apply(input)
            let recovered = library.archive.filter { !oldIDs.contains($0.id) }
            let distinct = Set(recovered.compactMap(\.url))
            let expected = Int(ProcessInfo.processInfo.environment["ARK_EXPECT_RECOVERED_ARCHIVE"] ?? "") ?? 0
            guard recovered.count == expected, report[.archive].added == expected,
                  distinct.count == expected, oldURLs.isDisjoint(with: distinct),
                  zip(before, identities()).allSatisfy({ Set($0).isSubset(of: Set($1)) }),
                  ArcSummary.Kind.allCases.allSatisfy({ $0 == .archive || report[$0].added == 0 }) else {
                throw CheckFailure("Unexpected change on first import after repair")
            }
            note("PASS \(expected) distinct previously omitted closures")
        }
        for pass in 1...2 {
            let before = identities()
            let names = Dictionary(uniqueKeysWithValues: library.regularSpaces.map { ($0.id, $0.name) })
            let report = await ArcMigrationMerge(into: library, options: options).apply(input)
            let after = identities()
            note("Pass \(pass) counts \(before.map(\.count)) -> \(after.map(\.count))")
            for kind in ArcSummary.Kind.allCases where report[kind].total > 0 {
                let r = report[kind]
                note("\(kind.rawValue) added=\(r.added) updated=\(r.updated) existing=\(r.existing) skipped=\(r.skipped)")
            }
            // A clean library already has starter Spaces, even for a one-Space fixture.
            let initialImport = pass == 1 && !verifyRepair && before.dropFirst(2).dropLast().allSatisfy(\.isEmpty)
            guard zip(before, after).allSatisfy({ old, new in
                Set(old).isSubset(of: Set(new)) && (initialImport || old.count == new.count)
            }) else {
                throw CheckFailure("Existing import identities changed")
            }
            guard library.regularSpaces.allSatisfy({ names[$0.id] == nil || names[$0.id] == $0.name }) else {
                throw CheckFailure("Import renamed an existing Space")
            }
            guard pass == 1 || report.rows.values.allSatisfy({ $0.added == 0 }) else {
                throw CheckFailure("Repeating import added records")
            }
        }
        try checkPasswordOrigins(home: home)
        note("PASS arc-recovery")
    }

    private func checkPasswordOrigins(home: URL) throws {
        let sites = ["https://site.invalid:8443", "https://site.invalid:9443", "http://site.invalid:8443",
                     "https://sub.site.invalid:8443", "http://localhost:3000", "http://[::1]:8080",
                     "https://site.invalid:80"]
        let file = home.appending(path: UUID().uuidString + ".csv")
        let rows = (sites + ["https://site.invalid:0", "http://site.invalid:65536"]).map { "\($0)/path,test,fixture" }
        try (["url,username,password"] + rows).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        var seen = Set<PasswordVault.Entry>()
        func run() -> PasswordCSV.Report {
            PasswordCSV.run(file: file) { entry, _, _ in
                seen.insert(entry).inserted ? errSecSuccess : errSecDuplicateItem
            }
        }
        let first = run(), repeatRun = run()
        guard first.saved == sites.count, first.skipped == 2, repeatRun.duplicates == sites.count,
              repeatRun.saved == 0, Set(seen.map(\.host)) == Set(sites),
              PasswordCSV.siteHost("https://SITE.invalid:443") == "site.invalid",
              PasswordCSV.siteHost("http://site.invalid:80") == "site.invalid",
              sites.allSatisfy({ site in (sites + ["site.invalid"]).filter { PasswordSite.sameSite(site, $0) } == [site] })
        else { throw CheckFailure("Custom port origin isolation") }
        note("PASS \(first.saved) synthetic custom origins and \(repeatRun.duplicates) repeats in memory")
    }

    // A synthetic Arc sidebar points to a loopback test site. Each profile gets
    // a different non-secret marker at the same origin, shared by its Spaces.
    // Never read a source browser's cookies, account names or site storage.
    private func checkArcSiteContinuity(_ browser: Browser, base: URL) async throws {
        let library = browser.library
        let seed = mode == "arc-site-seed"
        guard AppFolders.isSandboxed, base.scheme == "http", base.port != nil, !library.syncCoordinator.isConfigured,
              seed ? library.settings.websiteProfiles.isEmpty : library.settings.websiteProfiles.count == 17
        else { throw CheckFailure("Expected the isolated site continuity fixture") }
        guard let engine = library.engine as? WebKitEngine, engine.passwordCaptureEnabled else {
            throw CheckFailure("Expected WebKit and default Ark save preference")
        }
        if seed {
            guard !engine.prefersSystemAutoFill else { throw CheckFailure("Unexpected AutoFill preference") }
            library.preferSystemAutoFill(true)
        }
        guard engine.prefersSystemAutoFill, !engine.passwordCaptureEffective else {
            throw CheckFailure("System AutoFill did not suppress Ark prompts across launches")
        }
        let entitled = engine.info.capabilities.contains(.passkeys)
        guard entitled || WebsiteSignIn.passkeys(entitled: false) == .unavailable else {
            throw CheckFailure("Passkey access advertised without an entitlement")
        }
        note("Browser entitlement: \(entitled), Touch ID: \(WebsiteSignIn.touchID.rawValue)")
        // The last two are negative controls. The user deselects one Space
        // and all of one other profile. Only 18 profiles / 30 Spaces should land.
        let spaces: [[String: Any]] = (0..<32).map { i in
            let n = i == 31 ? 18 : i % 18
            var entry: [String: Any] = ["id": "qa-\(i)", "title": "QA Space \(i)", "containerIDs": ["unpinned", "list-\(i)"]]
            if n != 0 { entry["profile"] = ["custom": ["directoryBasename": "Profile \(n)"]] }
            return entry
        }
        let items: [[String: Any]] = (0..<32).flatMap { i -> [[String: Any]] in
            let url = base.appending(path: "ark-site/\(i)").absoluteString
            return [["id": "list-\(i)", "childrenIds": ["tab-\(i)"]],
                    ["id": "tab-\(i)", "data": ["tab": ["savedURL": url]]]]
        }
        let root = AppFolders.support.appending(path: "Synthetic Arc")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = ImportSource(id: "arc", name: "Arc", kind: .chromium(dataDir: root.appending(path: "User Data")), profiles: [])
        func writeSidebar(_ rows: [[String: Any]]) throws {
            let data = try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [["spaces": rows, "items": items]]]])
            try data.write(to: root.appending(path: "StorableSidebar.json"), options: .atomic)
        }
        try writeSidebar(spaces)
        func capture(_ flow: SetupMigration, _ name: String) async throws {
            guard ProcessInfo.processInfo.environment["ARK_SITE_PREVIEW"] == "1" else { return }
            let content = ZStack {
                SetupAtmosphere()
                SetupMigrationPage(flow: flow, library: library, onBack: {}, onFinish: {}).padding(.top, 50)
            }.frame(width: 1080, height: 658).tint(.jade).environment(library)
            let controller = NSHostingController(rootView: content)
            let panel = NSWindow(contentViewController: controller)
            panel.appearance = NSAppearance(named: name == "options" ? .aqua : .darkAqua)
            panel.center()
            panel.orderFront(nil)
            defer { panel.orderOut(nil) }
            await pause(0.65)
            let windows = try await SCShareableContent.currentProcess.windows
            guard let target = windows.first(where: { $0.windowID == CGWindowID(panel.windowNumber) }) else {
                throw CheckFailure("No preview")
            }
            let config = SCStreamConfiguration()
            config.ignoreShadowsSingleWindow = true
            config.showsCursor = false
            config.width = Int(panel.frame.width * panel.backingScaleFactor)
            config.height = Int(panel.frame.height * panel.backingScaleFactor)
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw CheckFailure("No PNG") }
            try png.write(to: root.appending(path: name + ".png"))
        }
        func merge(first: Bool) async throws {
            let flow = SetupMigration()
            flow.pick(source)
            flow.advance()
            for _ in 0..<100 where flow.loading { await pause(0.05) }
            guard flow.phase == .profiles, flow.profiles.count == 19 else { throw CheckFailure("Profile preview") }
            flow.selectProfiles(flow.selectedProfiles.subtracting(["Profile 18"]))
            flow.advance()
            guard flow.phase == .options, !flow.passwords.selected else { throw CheckFailure("Unexpected password consent") }
            flow.selectMode(.custom)
            for _ in 0..<100 where flow.counting { await pause(0.05) }
            guard flow.estimates.spaces.count == 31 else { throw CheckFailure("Excluded profile in preview") }
            flow.excludedSpaces = ["qa-30"]
            flow.refresh() // Dismissing More options refreshes the category counts.
            for _ in 0..<100 where flow.counting { await pause(0.05) }
            guard flow.estimates.totals[.spaces] == 30, flow.estimates.totals[.tabs] == 30 else {
                throw CheckFailure("Excluded Space in preview")
            }
            if first { try await capture(flow, "options") }
            flow.start(in: library, reduced: true)
            for _ in 0..<200 where flow.busy { await pause(0.05) }
            guard flow.phase == .summary, let summary = flow.arcReport,
                  summary[.profiles].total == 18, summary[.spaces].total == 30, summary.skipped == 0,
                  library.settings.websiteProfiles.count == 17,
                  !library.regularSpaces.contains(where: { ["QA Space 30", "QA Space 31"].contains($0.name) }),
                  first ? summary[.spaces].added == 30 : summary.changes == 0
            else { throw CheckFailure("Unexpected Arc profile or Space change") }
            if first { try await capture(flow, "receipt") }
        }
        if seed { try await merge(first: true) }
        // On relaunch, check persistence before invoking the importer again.
        try await checkSiteMarkers(browser, base: base, phase: seed ? "seed" : "verify")
        try await checkPrivateSite(library, base: base)
        try await merge(first: false)
        if seed {
            var moved = spaces
            moved[0]["profile"] = moved[1]["profile"]
            try writeSidebar(moved)
            let shared = try JSONSerialization.data(withJSONObject: ["space": spaces[0], "items": Array(items.prefix(2))] as [String: Any])
            try await checkArcProfileConflict(browser, base: base, source: source, shared: String(decoding: shared, as: UTF8.self))
            try writeSidebar(spaces)
            _ = try await URLSession.shared.data(from: base.appending(path: "repeat"))
            try await checkSiteMarkers(browser, base: base, phase: "repeat")
        }
        guard library.saveNow(sync: false) else { throw CheckFailure("Could not persist QA state") }
        note("PASS \(mode) 18 isolated website stores, 30 imported Spaces, profile and Space exclusions")
    }

    private func checkPrivateSite(_ library: Library, base: URL) async throws {
        let probe = base.appending(path: "private-probe")
        library.openWindow(.privateTab(probe))
        defer { library.windows.first(where: \.isPrivateWindow)?.closePrivateWindow() }
        for _ in 0..<100 {
            await pause(0.08)
            if let window = library.windows.first(where: \.isPrivateWindow),
               let web = window.currentController?.page.view as? WKWebView,
               !web.configuration.websiteDataStore.isPersistent, web.url == probe, web.title == "Private QA" { return }
        }
        throw CheckFailure("Private browsing was not isolated")
    }

    private func checkArcProfileConflict(_ browser: Browser, base: URL, source: ImportSource, shared: String) async throws {
        let library = browser.library
        guard let original = library.regularSpaces.first(where: { $0.name == "QA Space 0" }),
              original.websiteProfileID == nil else { throw CheckFailure("Missing Default Space") }
        let ids = original.allTabs.map(\.id)
        let url = base.appending(path: "declined-archive").absoluteString
        let archive = """
        {"items":["conflict",{"source":{"space":{"_0":"qa-0"}},"archivedAt":86400,
            "sidebarItem":{"data":{"tab":{"savedURL":"\(url)"}}}},
            "shared",{"source":{"space":{"_0":"qa-0"}},"archivedAt":86400,
            "sidebarItem":{"data":{"sharedObject":{"sidebarData":{"space":{"_0":\(shared)}}}}}}]}
        """
        var options = ArcSelection(mode: .custom, excludedProfiles: ["Profile 18"], excludedSpaces: ["qa-30"])
        var input = try await ArcMigration.read(source, selection: options)
        input.archive = try ArcArchiveImport(data: Data(archive.utf8), spaceIDs: ["qa-0"])
        for includeSpaces in [true, false] {
            options.spaces = includeSpaces
            let report = await ArcMigrationMerge(into: library, options: options).apply(input)
            guard report.changes == 0, report[.spaces].skipped == (includeSpaces ? 1 : 0),
                  report[.archive].skipped == 1, report[.shared].skipped == 1, library.archivedSpaces.isEmpty,
                  original.websiteProfileID == nil, original.allTabs.map(\.id) == ids,
                  !library.archive.contains(where: { $0.url?.absoluteString == url })
            else { throw CheckFailure("Re-import crossed an Ark profile boundary") }
        }
    }

    private func checkSiteMarkers(_ browser: Browser, base: URL, phase: String) async throws {
        var stores = [UUID?]()
        for i in 0..<30 {
            let n = i % 18
            guard let space = browser.library.regularSpaces.first(where: { $0.name == "QA Space \(i)" }),
                  space.listedToday.count == 1, let tab = space.listedToday.first,
                  tab.url == base.appending(path: "ark-site/\(i)") else { throw CheckFailure("Unexpected test tab \(i)") }
            browser.selectSpace(space)
            browser.select(tab)
            guard let web = browser.currentController?.page.view as? WKWebView else { throw CheckFailure("Missing test view") }
            let store = web.configuration.websiteDataStore
            guard store.isPersistent, store.identifier == space.websiteProfileID, (store.identifier == nil) == (n == 0),
                  i < 18 ? !stores.contains(store.identifier) : stores[n] == store.identifier
            else { throw CheckFailure("Site store mismatch for test Space \(i)") }
            stores.append(store.identifier)
            if phase == "repeat" { web.reloadFromOrigin() }
            var ready = false
            for _ in 0..<100 {
                await pause(0.08)
                if web.url == tab.url, !web.isLoading, web.title == "Ark QA \(phase) \(i)" {
                    ready = true
                    break
                }
            }
            guard ready else { throw CheckFailure("Site state mismatch for test Space \(i) during \(phase)") }
            // Only the synthetic loopback form. Don't request a credential,
            // read any input values, or submit data to the test site.
            let checked = try await web.callAsyncJavaScript("""
                const [account, password] = document.forms[0].elements;
                if (account.autocomplete !== 'username webauthn' || password.autocomplete !== 'current-password')
                    return false;
                account.focus();
                if (document.activeElement !== account) return false;
                password.focus();
                if (document.activeElement !== password) return false;
                password.blur();
                return window.__arkSavePasswords === false;
                """, arguments: [:], in: nil, contentWorld: .world(name: "ark.password-capture"))
            guard checked as? Bool == true else { throw CheckFailure("System AutoFill handoff in Space \(i)") }
            guard let items = PageMenuItems.provider?(web, .zero), !items.isEmpty,
                  !items.contains(where: { $0.title == "Save Password from Page…" }) else {
                throw CheckFailure("Unexpected Ark password menu in Space \(i)")
            }
            if phase == "verify", i == 0 {
                // Switch providers with a live document and verify both transitions without a reload.
                for preferSystem in [false, true] {
                    browser.library.preferSystemAutoFill(preferSystem)
                    let menu = PageMenuItems.provider?(web, .zero) ?? []
                    guard !menu.isEmpty, menu.contains(where: { $0.title == "Save Password from Page…" }) == !preferSystem else {
                        throw CheckFailure("Ark password menu did not follow the selected provider")
                    }
                    var updated = false
                    for _ in 0..<40 {
                        await pause(0.05)
                        let flag = try await web.callAsyncJavaScript("return window.__arkSavePasswords;",
                            arguments: [:], in: nil, contentWorld: .world(name: "ark.password-capture"))
                        if flag as? Bool == !preferSystem { updated = true; break }
                    }
                    guard updated else { throw CheckFailure("Live form did not follow the selected provider") }
                }
                note("PASS live provider changes restored and paused Ark saving")
            }
        }
        note("PASS \(phase) native sign-in fields, Ark capture suppressed in all 30 Spaces")
    }

    /// An empty split view can expose its controls to accessibility while painting only the toolbar.
    /// Sample the synthetic window below the toolbar, excluding the edges and the divider.
    private func reviewHasContent(_ window: NSWindow) -> Bool {
        guard let view = window.contentView, view.bounds.width >= 490, view.bounds.height > 170,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / view.bounds.width
        func hasContrast(_ columns: Range<Int>) -> Bool {
            var low: CGFloat = 1, high: CGFloat = 0
            for y in stride(from: Int(85 * scale), to: image.pixelsHigh - Int(85 * scale), by: 3) {
                for x in stride(from: Int(CGFloat(columns.lowerBound) * scale),
                                to: Int(CGFloat(columns.upperBound) * scale), by: 3) {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.alphaComponent > 0.5 else { continue }
                    low = min(low, color.greenComponent)
                    high = max(high, color.greenComponent)
                    if high - low > 0.3 { return true }
                }
            }
            return false
        }
        return hasContrast(20..<150) && hasContrast(320..<Int(view.bounds.width - 24))
    }

    /// Run twice with the same isolated preference domain and a synthetic snapshot on stdin.
    /// The helper app has no network entitlement. It never reads a source browser or a cookie store.
    private func checkSignInReview(_ browser: Browser) async throws {
        let library = browser.library
        guard AppFolders.isSandboxed, !library.syncCoordinator.isConfigured else { throw CheckFailure("Expected isolated app") }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let fixture = try JSONDecoder().decode(BrowserSnapshot.self, from: data)
        guard !fixture.spaces.isEmpty, let profiles = fixture.settings?.websiteProfiles else { throw CheckFailure("Empty fixture") }
        let review = library.signInReview
        library.settings.websiteProfiles = profiles
        library.spaces = fixture.spaces.map(Space.init)
        library.favoritesByProfile = fixture.profileFavorites ?? [:]
        let verifying = mode == "review-verify"
        let privateSite = URL(string: "https://private.invalid/")!
        library.spaces[0].today.append(BrowserTab(url: privateSite, isPrivate: true))
        let agent = Space(name: "Agent", today: [BrowserTab(url: privateSite)])
        Preferences.agentSpaceID = agent.id
        library.spaces.append(agent)
        guard SignInReview.Site.origin(URL(string: "https://user@site.invalid/")) == nil,
              SignInReview.Site.origin(URL(string: "http://site.invalid/")) == nil,
              SignInReview.Site.origin(URL(string: "https://SITE.invalid:443/a?x=1#end"))?.absoluteString == "https://site.invalid/",
              SignInReview.Site.origin(URL(string: "https://site.invalid:8443/path"))?.absoluteString == "https://site.invalid:8443/"
        else { throw CheckFailure("Origin filter") }
        let initial = library.allTabs.map(\.id)
        library.openSettings(pane: "general")
        await pause(0.5)
        library.openSignInReview()
        var reviewWindow: NSWindow? {
            NSApp.windows.first { $0.isVisible && $0.title == "Review Sign-Ins" }
        }
        for _ in 0..<50 where reviewWindow == nil { await pause(0.1) }
        guard let window = reviewWindow else {
            note("Visible scenes: " + NSApp.windows.filter(\.isVisible).map { $0.identifier?.rawValue ?? "-" }.joined(separator: ","))
            throw CheckFailure("Review window")
        }
        guard review.groups.count == profiles.count + 1 else { throw CheckFailure("Missing profile") }
        var rendered = false
        for _ in 0..<20 {
            rendered = reviewHasContent(window)
            if rendered { break }
            await pause(0.1)
        }
        guard rendered else { throw CheckFailure("Blank review sidebar or checklist") }
        guard library.allTabs.map(\.id) == initial else { throw CheckFailure("Unexpected tab on passive launch") }
        let sites = review.groups.flatMap(\.sites)
        let empty = review.groups.count { $0.sites.isEmpty }
        var drafts = 0
        for group in review.groups {
            let profile = UUID(uuidString: group.id)
            let existing = library.regularSpaces.first { $0.id != agent.id && $0.websiteProfileID == profile }
            if let site = group.sites.first, existing == nil {
                let count = library.spaces.count
                guard !review.open(site, in: library), review.offerSpace(for: group, in: library),
                      browser.draftSpace?.websiteProfileID == site.profile else { throw CheckFailure("Missing Space draft") }
                browser.dismissSpaceCreation()
                guard browser.draftSpace == nil, library.spaces.count == count else { throw CheckFailure("Draft cancel") }
                drafts += 1
            }
            // Exercise even empty profiles, only in the disposable fixture. Keep the original counts separate.
            let target = existing ?? library.addSpace()
            target.websiteProfileID = profile
            if group.sites.isEmpty { target.today.append(BrowserTab(url: URL(string: "https://empty-profile.invalid/"))) }
        }
        guard sites.allSatisfy({ review.destination(for: $0, in: library) != nil })
        else { throw CheckFailure("Missing destination after assigning Space") }
        review.prepare(in: library)
        let groups = review.groups
        let first = groups.compactMap { $0.sites.first }
        guard first.count == groups.count, Set(sites.map(\.id)).count == sites.count,
              sites.allSatisfy({ $0.origin.host?.hasSuffix(".invalid") == true && $0.origin != privateSite
                  && review.destination(for: $0, in: library) != nil }),
              review.reviewed == (verifying ? Set(first.map(\.id)) : []),
              !verifying || review.selection == groups.last?.id
        else { throw CheckFailure("Isolation, deduplication, or resumed progress") }
        for group in groups {
            review.selection = group.id
            await pause(0.12)
            guard window.isVisible, review.selection == group.id else { throw CheckFailure("Lost selection") }
            guard let site = group.sites.first else { continue }
            guard FavoriteProfileKey.key(for: site.profile) == group.id, review.open(site, in: library)
            else { throw CheckFailure("Site unavailable") }
            guard browser.currentSpace.id == site.spaceID, browser.currentSpace.websiteProfileID == site.profile
            else { throw CheckFailure("Wrong destination") }
            guard browser.currentTab?.url == site.origin else { throw CheckFailure("Wrong URL") }
            guard review.reviewed.contains(site.id) == verifying else { throw CheckFailure("Implicit completion") }
            let count = library.allTabs.count
            guard review.open(site, in: library), library.allTabs.count == count else { throw CheckFailure("Duplicate tab") }
            if !verifying { review.mark(site, reviewed: true) }
            window.makeKeyAndOrderFront(nil)
        }
        if verifying, let site = first.first {
            review.prepare(in: library, profiles: [FavoriteProfileKey.key(for: site.profile)])
            guard review.groups.count == 1, review.reviewed.contains(site.id) else { throw CheckFailure("Scoped review") }
            review.mark(site, reviewed: false)
            guard !review.reviewed.contains(site.id) else { throw CheckFailure("Undo") }
            review.reset()
            guard SignInReview().reviewed.isEmpty else { throw CheckFailure("Reset") }
        }
        UserDefaults.standard.synchronize()
        note("PASS \(mode) profiles=\(groups.count) spaces=\(fixture.spaces.count) sites=\(sites.count) opened=\(first.count) empty=\(empty) drafts=\(drafts)")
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
        if mode == "review-seed" || mode == "review-verify" {
            try await checkSignInReview(browser)
            return
        }
        if mode == "arc-site-seed" || mode == "arc-site-verify" {
            try await checkArcSiteContinuity(browser, base: base)
            return
        }
        if mode == "arc-recovery" {
            try await checkArcRecovery(library, home: home)
            return
        }
        if mode == "arc-local-moves" {
            try await checkArcLocalMoves(browser, base: base)
            return
        }
        if ["arc-full", "arc-custom", "arc-repeat", "arc-changes", "arc-shared"].contains(mode) {
            try await checkArcMigration(browser, home: home)
            return
        }
        if mode.hasPrefix("mirror-") {
            try await mirroredSession(browser, base: base, home: home)
            return
        }
        if mode == "peek-capture" {
            let source = browser.newTab(url: base)
            browser.openGlance(base.appending(path: "capture"), profile: library.browsingProfile(in: browser.currentSpace), source: source)
            for _ in 0..<1200 {
                if let title = try? await browser.glance?.page.evaluate("return document.title", inWorld: "page") as? String,
                   title == "capture-active" {
                    guard let preview = browser.glance else { throw CheckFailure("Missing capturing preview") }
                    browser.dismissGlance()
                    guard browser.glance == nil, browser.parkedGlance == nil else { throw CheckFailure("Dismissed preview still attached") }
                    var ended = false
                    for _ in 0..<80 {
                        if try await preview.page.evaluate("return window.live.getVideoTracks()[0].readyState", inWorld: "page") as? String == "ended" {
                            ended = true
                            break
                        }
                        await pause(0.1)
                    }
                    guard ended else { throw CheckFailure("Display track still live after dismissal") }
                    note("PASS: live preview stream ended on dismissal")
                    return
                }
                await pause(0.25)
            }
            throw CheckFailure("No live capture observed")
        }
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
            let sidebar = try ArcSidebarImport(data: Data(contentsOf: file))
            let result = await ArcMigrationMerge(into: library, options: .sidebarOnly)
                .apply(ArcMigration(sidebar: sidebar)).result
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

    private func mirroredSession(_ browser: Browser, base: URL, home: URL) async throws {
        let library = browser.library
        let manifest = home.appending(path: "expected-mirrors.json")
        if mode == "mirror-seed" {
            UserDefaults.standard.set(true, forKey: Preferences.mirrorTabsKey)
            Preferences.hasSeenWelcome = true
            library.setTabMirroringEnabled(true)
            let first = browser.newTab(url: base.appending(path: "first"))
            _ = browser.newTab(url: base.appending(path: "second"))
            for _ in 0..<80 where browser.currentTab?.url?.lastPathComponent != "second" || first.mirroredTabID == nil { await pause(0.1) }
            library.openWindow()
            for _ in 0..<100 where library.windowsByAge.count < 2 { await pause(0.1) }
            guard let other = library.windowsByAge.last, other !== browser,
                  let second = other.today(in: browser.currentSpace).first(where: { $0.url?.lastPathComponent == "second" }) else {
                throw CheckFailure("Missing second window or mirror; windows=\(library.windowsByAge.count) rows=\(browser.currentSpace.today.map { $0.url?.lastPathComponent ?? "empty" })")
            }
            browser.select(first)
            other.select(second)
        }
        for _ in 0..<50 where library.windowsByAge.count < 2 { await pause(0.1) }
        guard library.windowsByAge.count == 2 else { throw CheckFailure("Expected two restored windows; got " + String(library.windowsByAge.count)) }
        var records: [String: [String]] = [:]
        for window in library.windowsByAge {
            let tabs = window.today(in: window.currentSpace).filter { $0.url?.host == base.host && $0.mirroredTabID != nil }
            guard let current = window.currentTab, tabs.count == 2 else { throw CheckFailure("Missing selected tab or mirror") }
            records[window.windowKey.uuidString] = [current.id.uuidString] + tabs.map { $0.id.uuidString + "/" + ($0.mirroredTabID?.uuidString ?? "") }
        }
        if mode == "mirror-seed" {
            try JSONEncoder().encode(records).write(to: manifest)
            await pause(1.5)
        } else {
            let expected = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: manifest))
            guard records == expected else { throw CheckFailure("Window keys, selections, order or mirror identity changed") }
        }
        note("PASS: both mirrored windows, tab order and independent selections " + mode)
    }

    private func note(_ line: String) { FileHandle.standardError.write(Data("[migration-check] \(line)\n".utf8)) }
    private func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
}
#endif
