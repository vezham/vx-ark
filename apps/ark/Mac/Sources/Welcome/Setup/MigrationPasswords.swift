import Foundation
import LocalAuthentication
import Observation

/// Per migration. Discovery uses only Ark's existing source metadata. Nothing is
/// read from the password store until the user opts in and approves this import.
@MainActor @Observable final class MigrationPasswords {
    private enum Source: Sendable {
        case chromium(ChromiumPasswords.Source)
        case gecko(GeckoPasswords.Source)
        case csv(URL)

        nonisolated func run() -> PasswordCSV.Report {
            switch self {
            case .chromium(let source): ChromiumPasswords.run(source)
            case .gecko(let source): GeckoPasswords.run(source)
            case .csv(let url): PasswordCSV.run(file: url)
            }
        }
    }

    private var matches: [Source] = []
    private(set) var checking = false
    private(set) var file: URL?
    private(set) var issue: String?
    private(set) var summary: String?
    private(set) var incomplete = false
    private(set) var status: String?
    var include = false
    var eligible: Int { matches.count }
    var selected: Bool { file != nil || (include && !matches.isEmpty) }
    var canChooseFile: Bool { !checking && (matches.isEmpty || issue != nil) }
    @ObservationIgnored private var lookup: Task<Void, Never>?
    @ObservationIgnored private var authentication: LAContext?
    @ObservationIgnored private var worker: Task<PasswordCSV.Report, Never>?

    func reset() {
        lookup?.cancel()
        lookup = nil
        checking = false
        matches = []
        include = false
        file = nil
        issue = nil
        summary = nil
        incomplete = false
        status = nil
    }

    func prepare(for browser: ImportSource, selectedProfiles: Set<String>) {
        reset()
        let directories = Set(browser.selectedDirectories(selectedProfiles).map(\.path))
        guard !directories.isEmpty else { return }
        checking = true
        lookup = Task { [weak self] in
            let candidates = await Task.detached(priority: .userInitiated) { () -> [Source] in
                var remaining = directories
                switch browser.kind {
                case .chromium:
                    return ChromiumPasswords.sources().compactMap { source in
                        remaining.remove(source.directory.path) == nil ? nil : .chromium(source)
                    }
                case .gecko:
                    let profiles = GeckoPasswords.sources().filter { remaining.remove($0.directory.path) != nil }
                    // Avoid offering a partial direct import for mixed Firefox versions.
                    guard !profiles.contains(where: \.requiresFirefoxExport) else { return [] }
                    return profiles.map(Source.gecko)
                case .safari: return []
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            matches = candidates
            checking = false
            lookup = nil
        }
    }

    func chooseFile(_ url: URL?) {
        guard url == nil || canChooseFile else { return }
        include = false
        file = url
        issue = nil
    }

    func interrupt() {
        authentication?.invalidate()
        worker?.cancel()
    }

    private func authorize(browser: String) async throws {
        guard selected else { return }
        let context = LAContext()
        authentication = context
        status = "Waiting for macOS approval…"
        defer {
            context.invalidate()
            if authentication === context {
                authentication = nil
                status = nil
            }
        }
        let reason =
            file == nil
            ? "Import saved passwords from \(browser) into Ark"
            : "Import passwords from the selected CSV into Ark"
        let approved = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        try Task.checkCancellation()
        guard approved else { throw CancellationError() }
    }

    /// One fresh approval for the selected batch. Only counts reach the receipt.
    func importSelected(browser: String, willSave: () -> Void) async throws -> Int {
        let requests: [Source] = file.map { [.csv($0)] } ?? (include ? matches : [])
        guard !requests.isEmpty else { return 0 }
        try await authorize(browser: browser)
        try Task.checkCancellation()
        willSave()
        status = "Importing saved passwords…"
        defer { status = nil }
        var saved = 0
        var duplicates = 0
        var skipped = 0
        var changedPolicy = false
        var failure: String?
        for request in requests {
            let job = Task.detached(priority: .userInitiated) { request.run() }
            worker = job
            let report = await job.value
            worker = nil
            saved += report.saved
            duplicates += report.duplicates
            skipped += report.skipped
            if !report.neverSites.isEmpty {
                PasswordSavePolicy.block(report.neverSites)
                changedPolicy = true
            }
            if job.isCancelled {
                failure = "Password import was interrupted."
                break
            }
            if let problem = report.error {
                failure = problem
                break
            }
        }
        if let failure, saved == 0, !changedPolicy {
            issue = failure
            throw ImportFailure(message: failure)
        }
        var notes: [String] = []
        if duplicates > 0 { notes.append("\(duplicates) already saved") }
        if skipped > 0 { notes.append("\(skipped) skipped") }
        if let failure { notes.append(failure) }
        incomplete = failure != nil || skipped > 0
        summary = notes.isEmpty ? nil : "Passwords · " + notes.joined(separator: " · ")
        return saved
    }

    private struct ImportFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
