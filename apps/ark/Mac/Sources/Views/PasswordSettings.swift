import SwiftUI
import LocalAuthentication
import Security
import AppKit
import UniformTypeIdentifiers
import WebKitEngine

/// Manual Keychain management; page autofill and browser imports are separate work.
struct PasswordSettings: View {
    @Environment(Library.self) private var library
    @AppStorage("ark.passwords.suggestions") private var suggestions = true
    @AppStorage("ark.passwords.offerSave") private var offerSave = true
    @AppStorage("ark.passwords.requireFillAuthentication") private var requireFillAuthentication = true
    @AppStorage("ark.contacts.suggestions") private var contactSuggestions = false
    @State private var unlocked = false
    @State private var entries: [PasswordVault.Entry] = []
    @State private var search = ""
    @State private var host = ""
    @State private var account = ""
    @State private var password = ""
    @State private var error: String?
    @State private var deleting: PasswordVault.Entry?
    @State private var revealed: PasswordVault.Entry?
    @State private var revealedPassword = ""
    @State private var hideTask: Task<Void, Never>?
    @State private var authentication: LAContext?
    @State private var authenticationID: UUID?
    @State private var lockTask: Task<Void, Never>?
    @State private var importing = false
    @State private var importTask: Task<Void, Never>?
    @State private var importMessage: String?
    @State private var feedback: String?
    @State private var browserSources: [ChromiumPasswords.Source] = []
    @State private var geckoSources: [GeckoPasswords.Source] = []
    @State private var neverSites: [String] = []

    var body: some View {
        Form {
            Toggle("Offer to fill my contact details", isOn: $contactSuggestions).id("Offer to fill my contact details")
            Toggle("Offer saved accounts on sign-in fields", isOn: $suggestions).id("Offer saved accounts on sign-in fields")
            Toggle("Require authentication before filling", isOn: $requireFillAuthentication).id("Require authentication before filling")
                .onChange(of: requireFillAuthentication) { PasswordFillProof.shared.clear() }
            Toggle("Offer to save submitted passwords", isOn: $offerSave).id("Offer to save submitted passwords")
                .onChange(of: offerSave) { _, enabled in
                    (library.engine as? WebKitEngine)?.passwordCaptureEnabled = enabled
                    if !enabled { library.controllers.values.forEach { $0.discardPendingSignIn() } }
                }
            Text("An enabled password-manager extension can temporarily suppress save offers.")
                .font(.caption).foregroundStyle(.secondary)
            if unlocked {
                Section("Saved accounts") {
                    if let feedback { Text(feedback).font(.caption).foregroundStyle(.secondary) }
                    if entries.isEmpty { Text("No passwords saved in Ark.").foregroundStyle(.secondary) }
                    if !entries.isEmpty {
                        TextField("Search sites and accounts", text: $search)
                        if filteredEntries.isEmpty { Text("No matching accounts.").foregroundStyle(.secondary) }
                    }
                    ForEach(filteredEntries) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.host)
                                Text(entry.account.isEmpty ? "No account name" : entry.account).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(revealed == entry ? "Hide" : "Show") { toggleReveal(entry) }
                            Button("Copy") { copy(entry) }
                            Button("Remove…", role: .destructive) { deleting = entry }
                        }
                        if revealed == entry { Text(revealedPassword).textSelection(.enabled) }
                    }
                }.id("Saved accounts")
                Section("Add or update") {
                    TextField("Website host or host:port", text: $host)
                    TextField("Account", text: $account)
                    SecureField("Password", text: $password)
                    Button("Save Password") { save() }.disabled(host.isEmpty || password.isEmpty)
                }
                Section("Import passwords") {
                    Button("Import CSV…") { importing = true }.disabled(importTask != nil)
                    if !browserSources.isEmpty || !geckoSources.isEmpty {
                        Menu("Import from Browser") {
                            ForEach(browserSources) { source in
                                Button(source.name) { importBrowser(source) }
                            }
                            if geckoSources.contains(where: \.requiresFirefoxExport) {
                                Button("Firefox CSV…") { importing = true }
                            }
                            ForEach(geckoSources.filter { !$0.requiresFirefoxExport }) { source in
                                Button(source.name) { runImport { GeckoPasswords.run(source) } }
                            }
                        }.disabled(importTask != nil)
                        if geckoSources.contains(where: \.requiresFirefoxExport) {
                            Text(GeckoPasswords.exportHint).font(.caption).foregroundStyle(.secondary)
                        }
                        if !browserSources.isEmpty {
                            Text("macOS may ask for a Chromium browser’s Safe Storage key.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Existing accounts are kept. The original file stays where you saved it.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let importMessage { Text(importMessage).font(.caption) }
                }.id("Import passwords")
                if !neverSites.isEmpty {
                    Section("Sites never asked to save") {
                        ForEach(neverSites, id: \.self) { site in
                            HStack {
                                Text(site)
                                Spacer()
                                Button("Allow Offers") { PasswordSavePolicy.allow(site); neverSites = PasswordSavePolicy.sites }
                            }
                        }
                    }.id("Sites never asked to save")
                }
                Button("Lock") { lock() }
            } else {
                Section {
                    Text("Ark keeps saved passwords in your Mac’s Keychain.")
                    Button("Unlock Passwords…") { unlock() }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .onDisappear { lock() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in lock() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked"))) { _ in lock() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText]) { result in
            guard unlocked else { return }
            switch result {
            case .success(let url): importCSV(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .confirmationDialog("Remove this password?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { entry in
            Button("Remove", role: .destructive) {
                clearReveal()
                let status = PasswordVault.remove(entry)
                if status == errSecSuccess { refresh() } else { error = OSStatusError(status).localizedDescription }
                deleting = nil
            }
        } message: { entry in Text("Remove the saved password for \(entry.host)?") }
    }

    private var filteredEntries: [PasswordVault.Entry] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return entries }
        return entries.filter { $0.host.localizedStandardContains(term) || $0.account.localizedStandardContains(term) }
    }

    private func unlock() {
        let context = LAContext()
        var failure: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &failure) else {
            error = failure?.localizedDescription ?? "Authentication is unavailable."
            return
        }
        authentication?.invalidate()
        authentication = context
        let requestID = UUID()
        authenticationID = requestID
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Ark passwords") { success, failure in
            DispatchQueue.main.async {
                guard authenticationID == requestID else { return }
                authentication = nil; authenticationID = nil
                if success {
                    unlocked = true; refresh(); browserSources = ChromiumPasswords.sources(); geckoSources = GeckoPasswords.sources()
                    lockTask?.cancel()
                    lockTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(60))
                        guard !Task.isCancelled else { return }
                        lock()
                    }
                }
                else { error = failure?.localizedDescription ?? "Authentication was cancelled." }
            }
        }
    }

    private func toggleReveal(_ entry: PasswordVault.Entry) {
        if revealed == entry { clearReveal(); return }
        clearReveal()
        switch PasswordVault.password(for: entry) {
        case .success(let secret):
            revealed = entry; revealedPassword = secret
            hideTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                clearReveal()
            }
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    private func clearReveal() {
        hideTask?.cancel(); hideTask = nil; revealed = nil; revealedPassword = ""
    }

    private func copy(_ entry: PasswordVault.Entry) {
        switch PasswordVault.password(for: entry) {
        case .success(let secret):
            if PasswordClipboard.copy(secret) { feedback = "Password copied for 30 seconds." }
            else { error = "Could not copy the password." }
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    private func refresh() {
        neverSites = PasswordSavePolicy.sites
        switch PasswordVault.list() {
        case .success(let items): entries = items; error = nil
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    private func importCSV(_ url: URL) {
        runImport { PasswordCSV.run(file: url) }
    }

    private func importBrowser(_ source: ChromiumPasswords.Source) {
        runImport { ChromiumPasswords.run(source) }
    }

    private func runImport(_ operation: @escaping @Sendable () -> PasswordCSV.Report) {
        clearReveal()
        importMessage = "Importing…"
        importTask = Task { @MainActor in
            let worker = Task.detached(priority: .userInitiated) { operation() }
            let report = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard !Task.isCancelled, unlocked else { return }
            importTask = nil
            if let problem = report.error { error = problem; importMessage = nil }
            else {
                PasswordSavePolicy.block(report.neverSites)
                refresh()
                importMessage = "Imported \(report.saved); \(report.duplicates) already existed; \(report.skipped) skipped; \(report.neverSites.count) sites set to never ask."
            }
        }
    }

    private func save() {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let address = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: address), let site = PasswordSite.Origin(url),
              url.path().isEmpty, url.query() == nil, url.fragment() == nil else {
            error = "Enter a website host, such as example.com or example.com:8443."
            return
        }
        let status = PasswordVault.save(.init(host: site.key, account: account), password: password, scheme: site.scheme)
        guard status == errSecSuccess else { error = OSStatusError(status).localizedDescription; return }
        host = ""; account = ""; password = ""; refresh()
    }

    private func lock() {
        authentication?.invalidate(); authentication = nil; authenticationID = nil
        lockTask?.cancel(); lockTask = nil
        importTask?.cancel(); importTask = nil; importMessage = nil; importing = false; browserSources = []; geckoSources = []
        clearReveal(); unlocked = false; entries = []; neverSites = []; password = ""; search = ""; deleting = nil; feedback = nil
    }
}
