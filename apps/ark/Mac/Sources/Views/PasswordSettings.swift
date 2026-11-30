import SwiftUI
import LocalAuthentication
import Security
import AppKit

/// Manual Keychain management; page autofill and browser imports are separate work.
struct PasswordSettings: View {
    @State private var unlocked = false
    @State private var entries: [PasswordVault.Entry] = []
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

    var body: some View {
        Form {
            if unlocked {
                Section("Saved accounts") {
                    if entries.isEmpty { Text("No passwords saved in Ark.").foregroundStyle(.secondary) }
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.host)
                                Text(entry.account.isEmpty ? "No account name" : entry.account).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(revealed == entry ? "Hide" : "Show") { toggleReveal(entry) }
                            Button("Remove…", role: .destructive) { deleting = entry }
                        }
                        if revealed == entry { Text(revealedPassword).textSelection(.enabled) }
                    }
                }
                Section("Add or update") {
                    TextField("Website host", text: $host)
                    TextField("Account", text: $account)
                    SecureField("Password", text: $password)
                    Button("Save Password") { save() }.disabled(host.isEmpty || password.isEmpty)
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
                    unlocked = true; refresh()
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

    private func refresh() {
        switch PasswordVault.list() {
        case .success(let items): entries = items; error = nil
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    private func save() {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let components = URLComponents(string: "https://" + value), components.host == value,
              components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty, components.query == nil, components.fragment == nil else {
            error = "Enter a website host, such as example.com."
            return
        }
        let status = PasswordVault.save(.init(host: value, account: account), password: password)
        guard status == errSecSuccess else { error = OSStatusError(status).localizedDescription; return }
        host = ""; account = ""; password = ""; refresh()
    }

    private func lock() {
        authentication?.invalidate(); authentication = nil; authenticationID = nil
        lockTask?.cancel(); lockTask = nil
        clearReveal(); unlocked = false; entries = []; password = ""; deleting = nil
    }
}
