import AppKit
import SwiftUI

/// One session per Welcome tab or sheet. Browsers and credentials are never selected globally.
@MainActor @Observable final class SetupMigration {
    enum Phase { case browser, profiles, options, moving, extensions, permissions, summary }
    enum Mode { case all, custom }
    private(set) var phase = Phase.browser
    private(set) var sources = BrowserImport.detect()
    private(set) var source: ImportSource?
    private(set) var profiles: [ImportSource.Profile] = []
    private(set) var selectedProfiles: Set<String> = []
    private(set) var profileBookmarks: [String: Int] = [:]
    private(set) var mode = Mode.all
    private(set) var fields = Set<MigrationItem>()
    private(set) var estimates = MigrationCounts()
    private(set) var results = MigrationCounts()
    private(set) var arcReport: ArcSummary?
    private(set) var reviewProfiles = Set<String>()
    private(set) var extensions = MigrationExtensions()
    private(set) var error: String?
    private(set) var needsAccess = false
    private(set) var loading = false
    private(set) var counting = false
    private(set) var progress = 0
    private(set) var committing = false
    let passwords = MigrationPasswords()
    var range = ImportOptions.HistoryRange.all
    var bookmarkMode = ImportOptions.Bookmarks.pinsAndFavourites
    var excludedSpaces = Set<String>()
    var appearance = true
    var splits = true
    @ObservationIgnored private var preview: Task<Void, Never>?
    @ObservationIgnored private var transfer: Task<Void, Never>?

    var busy: Bool { phase == .moving }
    var categories: [MigrationItem] { source?.setupCategories ?? [] }
    var browsing: [MigrationItem] { categories.filter { mode == .all || fields.contains($0) } }
    var items: [MigrationItem] { browsing + (passwords.selected ? [.passwords] : []) }
    var directories: [URL] { source?.selectedDirectories(selectedProfiles) ?? [] }
    var canAdjustBookmarks: Bool {
        guard let source, !source.isArc, browsing.contains(.bookmarks) else { return false }
        return !source.hasSpaceFavourites || browsing.contains(.favourites)
    }
    var hasDetails: Bool {
        browsing.contains(.history) || canAdjustBookmarks
            || (source?.isArc == true && (browsing.contains(.spaces) || browsing.contains(.archive)))
            || (!estimates.spaces.isEmpty && browsing.contains(.spaces))
    }
    var needsSpace: Bool {
        guard mode == .custom, !excludedSpaces.isEmpty, !estimates.spaces.isEmpty,
            estimates.spaces.allSatisfy({ excludedSpaces.contains($0.id) })
        else { return false }
        return !browsing.isEmpty
            && browsing.allSatisfy {
                [.spaces, .pinned, .tabs, .archive].contains($0)
                    || ($0 == .favourites && source?.hasSpaceFavourites == true)
            }
    }
    var profileTitle: String {
        if selectedProfiles.count > 1 {
            return selectedProfiles.count == profiles.count ? "All profiles" : "\(selectedProfiles.count) profiles"
        }
        return profiles.first(where: { selectedProfiles.contains($0.folder) })?.name ?? ""
    }
    var canProceed: Bool {
        guard !loading else { return false }
        switch phase {
        case .browser: return source != nil
        case .profiles: return !selectedProfiles.isEmpty
        case .options:
            return !needsAccess && !needsSpace && (!browsing.isEmpty || passwords.selected)
        case .moving: return false
        case .extensions: return !extensions.preparing && !extensions.requested.isEmpty
        case .permissions: return !extensions.previews.isEmpty
        case .summary: return true
        }
    }
    private func plan(for source: ImportSource, counting: Bool = false) -> MigrationPlan {
        let custom = mode == .custom
        return MigrationPlan(
            source: source, profiles: profiles, selected: selectedProfiles,
            categories: Set(counting ? categories : browsing),
            range: custom ? range : .all, bookmarkMode: custom ? bookmarkMode : .pinsAndFavourites,
            excludedSpaces: custom ? excludedSpaces : [],
            appearance: !custom || appearance, splits: !custom || splits)
    }

    func pick(_ browser: ImportSource) {
        guard phase == .browser, !loading, browser != source else { return }
        reset()
        source = browser
        setProfiles(browser.profiles)
        fields = Set(categories)
    }
    private func setProfiles(_ list: [ImportSource.Profile]) {
        profiles = list
        selectedProfiles = Set(list.map(\.folder))
    }
    func selectProfiles(_ selected: Set<String>) {
        guard phase == .profiles else { return }
        selectedProfiles = selected.intersection(profiles.map(\.folder))
        excludedSpaces = []
        passwords.reset()
    }
    func selectMode(_ value: Mode) {
        guard mode != value else { return }
        mode = value
        refresh()
    }
    func toggle(_ item: MigrationItem) {
        guard mode == .custom, phase == .options, categories.contains(item) else { return }
        if !fields.insert(item).inserted {
            fields.remove(item)
            if item == .spaces {
                fields.subtract([.pinned, .tabs])
                if source?.hasSpaceFavourites == true { fields.remove(.favourites) }
            }
        } else if item == .pinned || item == .tabs || (item == .favourites && source?.hasSpaceFavourites == true) {
            fields.insert(.spaces)
        }
        error = nil
    }

    func advance() {
        guard canProceed, let source else { return }
        error = nil
        switch phase {
        case .browser:
            if source.isArc {
                loading = true
                preview = Task { [weak self] in
                    do {
                        let arc = try await ArcMigration.read(source)
                        guard !Task.isCancelled, let self else { return }
                        guard !arc.profiles.isEmpty else { throw ImportError.unreadable("Arc profiles") }
                        if profiles != arc.profiles { setProfiles(arc.profiles) }
                        loading = false
                        showProfilesOrOptions()
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.loading = false
                        self?.error = error.localizedDescription
                    }
                }
            } else {
                showProfilesOrOptions()
            }
        case .profiles: selectData()
        default: break
        }
    }
    private func showProfilesOrOptions() {
        guard profiles.count > 1, let source else {
            selectData()
            return
        }
        phase = .profiles
        preview?.cancel()
        preview = Task { [weak self, profiles] in
            for p in profiles where source.profiles.contains(p) {
                let request = ImportOptions(profile: p.folder, history: false, arcSpaces: false)
                let count = try? await BrowserImport.read(source, options: request).bookmarks.count
                guard !Task.isCancelled else { return }
                self?.profileBookmarks[p.folder] = count
            }
        }
    }
    private func selectData() {
        guard let source else { return }
        passwords.prepare(for: source, selectedProfiles: selectedProfiles)
        showOptions()
    }
    private func showOptions() {
        phase = .options
        refresh()
    }
    func refresh() {
        guard phase == .options, let source else { return }
        preview?.cancel()
        needsAccess = source.isSafari && !BrowserImport.canReadSafari
        estimates = MigrationCounts()
        counting = false
        // The full import card has no counts. Defer history reads until the user
        // asks for individual categories or confirms the transfer.
        guard !needsAccess, mode == .custom else { return }
        counting = true
        let request = plan(for: source, counting: true)
        preview = Task { [weak self] in
            var counts = MigrationCounts()
            do {
                if source.isArc {
                    let arc = try await ArcMigration.read(source, selection: request.arc, forCounts: true)
                    counts.include(arc, selection: request.arc)
                } else {
                    for folder in request.selectedFolders {
                        try Task.checkCancellation()
                        let data = try await request.readProfile(folder, preview: true)
                        counts.include(data, excluding: request.excludedSpaces)
                    }
                }
            } catch {
                counts = MigrationCounts()
                counts.notices = [error.localizedDescription]
            }
            guard !Task.isCancelled else { return }
            self?.estimates = counts
            self?.counting = false
        }
    }
    func estimate(_ item: MigrationItem) -> String {
        if counting { return "…" }
        if source?.id == "dia", [.spaces, .pinned, .favourites].contains(item) { return "—" }
        if !estimates.notices.isEmpty && estimates.totals[item] == nil { return "—" }
        return estimates.totals[item, default: 0].formatted()
    }

    func back() {
        guard !busy else { return }
        preview?.cancel()
        error = nil
        loading = false
        switch phase {
        case .profiles: phase = .browser
        case .options:
            passwords.reset()
            if profiles.count > 1 { showProfilesOrOptions() } else { phase = .browser }
        case .permissions:
            extensions.cancelReview()
            phase = .extensions
        case .extensions: skipExtensions()
        default: break
        }
    }
    func reset() {
        guard !busy else { return }
        reviewProfiles.removeAll()
        preview?.cancel()
        extensions.cancelReview()
        extensions = MigrationExtensions()
        if phase == .summary { sources = BrowserImport.detect() }
        phase = .browser
        source = nil
        profiles = []
        selectedProfiles = []
        profileBookmarks = [:]
        estimates = MigrationCounts()
        results = MigrationCounts()
        needsAccess = false
        mode = .all
        fields = []
        range = .all
        bookmarkMode = .pinsAndFavourites
        excludedSpaces = []
        appearance = true
        splits = true
        passwords.reset()
        arcReport = nil
        error = nil
        progress = 0
        counting = false
        loading = false
    }
    func abandonPreview() {
        // The same Welcome tab can reappear. Preserve reviewed packages and
        // the current counts, and cancel only an unfinished store request.
        if extensions.preparing { extensions.cancelReview() }
        if phase == .browser {
            preview?.cancel()
            loading = false
        }
    }
    func removePasswordFile() {
        guard phase == .options else { return }
        passwords.chooseFile(nil)
        error = nil
    }
    func choosePasswordFile(_ result: Result<URL, Error>) {
        guard phase == .options else { return }
        switch result {
        case .success(let url):
            passwords.chooseFile(url)
            error = nil
        case .failure(let failure):
            if (failure as? CocoaError)?.code != .userCancelled { error = failure.localizedDescription }
        }
    }
    func interruptPasswords() {
        if busy && passwords.selected {
            if committing { passwords.interrupt() } else { cancel() }
        }
    }
    func review(in library: Library) {
        guard phase == .extensions else { return }
        extensions.prepare(in: library) { [weak self] in self?.phase = .permissions }
    }
    func approve(in library: Library) {
        guard phase == .permissions else { return }
        extensions.install(in: library)
        phase = .summary
    }
    func skipExtensions() {
        extensions.cancelReview()
        phase = .summary
    }
    func cancel() {
        guard busy, !committing else { return }
        transfer?.cancel()
        passwords.interrupt()
        transfer = nil
        progress = 0
        showOptions()
    }

    func start(in library: Library, reduced: Bool) {
        guard phase == .options, canProceed, let source else { return }
        reviewProfiles.removeAll()
        preview?.cancel()
        let request = plan(for: source)
        phase = .moving
        error = nil
        progress = 0
        results = MigrationCounts()
        transfer = Task {
            do {
                // Validate all browsing data before asking for approval or saving anything.
                // If the user declines, no profile has been merged.
                var arc: ArcMigration?
                var batches: [(ImportedData, ImportOptions)] = []
                if !request.categories.isEmpty {
                    if source.isArc {
                        let snapshot = try await ArcMigration.read(source, selection: request.arc)
                        try Task.checkCancellation()
                        guard Set(snapshot.profiles.map(\.folder)) == Set(profiles.map(\.folder)),
                            snapshot.canImport(request.arc)
                        else { throw ImportError.unreadable("selected Arc profiles or Spaces") }
                        arc = snapshot
                    } else {
                        for folder in request.selectedFolders {
                            try Task.checkCancellation()
                            let data = try await request.readProfile(folder, preview: false)
                            batches.append((data, request.options(for: folder, preview: false)))
                        }
                        guard !batches.isEmpty else { throw ImportError.unreadable("selected profiles") }
                    }
                }
                try Task.checkCancellation()
                if passwords.selected {
                    let saved = try await passwords.importSelected(browser: source.name) {
                        committing = true
                    }
                    results.totals[.passwords] = saved
                }
                committing = true
                if let arc {
                    let merge = ArcMigrationMerge(into: library, options: request.arc)
                    let report = await merge.apply(arc)
                    if browsing.contains(where: { [.favourites, .pinned, .tabs, .bookmarks].contains($0) }) {
                        reviewProfiles = merge.reviewProfiles
                    }
                    arcReport = report
                    results.record(report)
                } else {
                    for (data, options) in batches {
                        let result = await library.land(data, from: source, options: options)
                        reviewProfiles.formUnion(result.reviewProfiles)
                        results.record(result)
                    }
                }
                WelcomeProgress.shared.complete(.importing)
                // Animate the receipt only after the importer has returned real counts.
                for index in items.indices {
                    progress = index + 1
                    if !reduced { try? await Task.sleep(for: .milliseconds(180)) }
                }
                if !request.categories.isEmpty, case .chromium = source.kind {
                    await extensions.discover(in: directories, library: library)
                }
                phase = extensions.matches.isEmpty ? .summary : .extensions
            } catch {
                guard !Task.isCancelled else { return }
                showOptions()
                self.error = error is CancellationError ? "Import cancelled." : error.localizedDescription
            }
            committing = false
            transfer = nil
        }
    }
}
