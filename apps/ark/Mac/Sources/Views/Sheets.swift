import SwiftUI
import AppKit
import BrowserCore
import BrowserEngine

/// A page's dialog, sign-in or permission request. Always names the site, so a page can't pass
/// itself off as the browser.
struct PromptSheet: View {
    @Environment(Browser.self) private var browser
    let prompt: Prompt
    @State private var text = ""
    @State private var user = ""
    @State private var password = ""

    var body: some View {
        if case .openApp(let app, let appURL, let host) = prompt.kind {
            OpenAppSheet(app: app, appURL: appURL, host: host) { browser.answer($0) }
        } else {
            dialog
        }
    }

    private var dialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            if let message, !message.isEmpty {
                ScrollView { Text(message).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
            }
            fields
            HStack {
                Spacer()
                if showsCancel {
                    Button(cancelTitle) { browser.answer(.cancel) }
                        .keyboardShortcut(.cancelAction)
                }
                Button(okTitle) { browser.answer(okResponse) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            if case .dialog(.prompt(_, _, let d)) = prompt.kind { text = d }
        }
    }

    private var title: String {
        switch prompt.kind {
        case .dialog(.alert(let host, _)), .dialog(.confirm(let host, _)), .dialog(.prompt(let host, _, _)):
            "\(host) says"
        case .dialog(.credentials(let host, _)):
            "Sign in to \(host)"
        case .permission(.screen, let host) where browser.glance?.id == prompt.tabID:
            "Choose a window to share with \(host)?"
        case .permission(let p, let host):
            "Allow \(host) to \(p.phrase)?"
        case .openApp(let app, _, let host):
            "Allow \(host) to open \(app)?"
        case .agent(let caller, _, let host):
            "Let \(caller) act on \(host)?"
        }
    }

    private var message: String? {
        switch prompt.kind {
        case .dialog(.alert(_, let m)), .dialog(.confirm(_, let m)), .dialog(.prompt(_, let m, _)): m
        case .dialog(.credentials(_, let realm)): realm.map { "The site says: “\($0)”" }
        case .permission(.screen, _): "macOS will ask you to select what to share."
        case .permission, .openApp: "You can change this later in Settings."
        case .agent(_, let action, _):
            "It wants to \(action.lowercased()). It works as you, in the Agent space where you can watch. You can take this back in Settings › Advanced › Agents, and Stop pauses every agent."
        }
    }

    @ViewBuilder private var fields: some View {
        switch prompt.kind {
        case .dialog(.prompt):
            TextField("", text: $text).textFieldStyle(.roundedBorder)
        case .dialog(.credentials):
            TextField("User name", text: $user).textFieldStyle(.roundedBorder).textContentType(.username)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder).textContentType(.password)
        default:
            EmptyView()
        }
    }

    private var showsCancel: Bool {
        if case .dialog(.alert) = prompt.kind { return false }
        return true
    }

    private var cancelTitle: String {
        if case .permission = prompt.kind { return "Don't Allow" }
        if case .openApp = prompt.kind { return "Don't Allow" }
        if case .agent = prompt.kind { return "Don't Allow" }
        return "Cancel"
    }

    private var okTitle: String {
        switch prompt.kind {
        case .permission: "Allow"
        case .openApp(let app, _, _): "Open \(app)"
        case .agent: "Allow on This Site"
        case .dialog(.credentials): "Sign In"
        default: "OK"
        }
    }

    private var okResponse: EngineDialogResponse {
        switch prompt.kind {
        case .dialog(.prompt): .text(text)
        case .dialog(.credentials): .credentials(user: user, password: password)
        default: .ok
        }
    }
}

private struct OpenAppSheet: View {
    let app: String
    let appURL: URL
    let host: String
    let answer: (EngineDialogResponse) -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                Text("Open in \(app)?").font(.title3.weight(.semibold))
                Text("\(host) wants to open this link in \(app).")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Button("Open") { answer(.ok) }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    Button("Not Now") { answer(.cancel) }
                        .buttonStyle(.glass).keyboardShortcut(.cancelAction)
                }
                GridRow {
                    Button("Always Open") { answer(Prompt.alwaysOpen) }.buttonStyle(.glass)
                    Button("Don’t Open") { answer(Prompt.neverOpen) }.buttonStyle(.glass)
                }
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            Text("Always Open and Don’t Open are remembered for \(host). Change them from the site menu or Settings › Privacy.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(width: 340)
    }
}

/// Recent entries get a day heading; older entries share a rolling week.
struct LibraryListPeriod: Hashable, Comparable {
    let daysAgo: Int

    init(_ date: Date, today: Date) {
        let calendar = Calendar.current
        let days = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                                   to: calendar.startOfDay(for: today)).day ?? 0)
        daysAgo = days < 7 ? days : days / 7 * 7
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.daysAgo < rhs.daysAgo }

    var title: String {
        switch daysAgo {
        case 0: "Today"
        case 1: "Yesterday"
        case 2..<7: "\(daysAgo) days ago"
        case 7: "1 week ago"
        default: "\(daysAgo / 7) weeks ago"
        }
    }
}

extension View {
    func editWebsiteProfile(_ pending: Binding<WebsiteProfileDraft?>, in library: Library) -> some View {
        let presented = Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })
        let title = pending.wrappedValue?.renamingID == nil ? "New Website Profile" : "Rename Website Profile"
        return alert(title, isPresented: presented, presenting: pending.wrappedValue) { draft in
            @Bindable var draft = draft
            TextField("Profile Name", text: $draft.name)
            Button("Cancel", role: .cancel) {}
            Button(draft.renamingID == nil ? "Create" : "Save") {
                if let id = draft.renamingID {
                    library.renameWebsiteProfile(id, to: draft.name)
                } else {
                    // A different window or sync can remove the target while the dialog is open.
                    guard library.regularSpaces.contains(where: { $0 === draft.space }),
                          draft.space.id != Preferences.agentSpaceID,
                          let profile = WebsiteProfile(name: draft.name) else { return }
                    library.settings.websiteProfiles.append(profile)
                    library.assignWebsiteProfile(profile.id, to: draft.space)
                }
            }
            .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { draft in
            if draft.renamingID == nil {
                Text("A profile keeps sign-ins and website data separate. Creating it will reload the tabs in “\(draft.space.name)”.")
            }
        }
    }

    func confirmProfileChange(_ pending: Binding<SpaceProfileChange?>, in library: Library) -> some View {
        let presented = Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })
        func name(_ id: UUID?) -> String {
            guard let id else { return "Default" }
            return library.settings.websiteProfiles.first { $0.id == id }?.name ?? "Unavailable"
        }
        let title = pending.wrappedValue.map { "Switch “\($0.space.name)” from \(name($0.sourceID)) to \(name($0.targetID))?" }
        return alert(title ?? "Switch Profile?", isPresented: presented, presenting: pending.wrappedValue) { change in
            Button("Cancel", role: .cancel) {}
            Button("Switch Profile") { change.apply(in: library) }
                .keyboardShortcut(.defaultAction)
        } message: { change in
            let warning = "Tabs will reload. You may need to sign in again. Favourites and extensions can differ by profile."
            Text(change.space.automaticGitHubFolderIDs.isEmpty ? warning : warning + " You’ll need to reactivate GitHub Live Folders.")
        }
    }

    func confirmSpaceDeletion(_ pending: Binding<Space?>, in library: Library) -> some View {
        let presented = Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })
        return alert("Delete Space?", isPresented: presented, presenting: pending.wrappedValue) { space in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                // Another window may have removed or replaced the Space while the alert was open.
                guard library.regularSpaces.contains(where: { $0 === space }) else { return }
                withAnimation(Motion.spring) { library.deleteSpace(space) }
            }
        } message: { space in
            Text("Move \(space.name), its tabs and folders to Trash on this Mac for 30 days?")
        }
    }

    func libraryPanelRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 8))
            .listRowSeparator(.hidden)
    }
}
