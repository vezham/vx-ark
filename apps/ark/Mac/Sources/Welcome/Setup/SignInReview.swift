import AppKit
import BrowserCore
import CryptoKit
import SwiftUI

/// A local checklist, independent of credentials, import receipts and browser sync.
@MainActor @Observable
final class SignInReview {
    static let windowID = "sign-in-review"
    private static let marksKey = "ark.signInReview.reviewed"
    private static let profileKey = "ark.signInReview.profile"

    struct Site: Identifiable {
        let id: String
        let origin: URL
        let profile: UUID?
        let spaceID: UUID?

        var label: String { String(origin.absoluteString.dropFirst("https://".count).dropLast()) }

        /// Never replay an imported path, query, embedded credential or fragment.
        static func origin(_ url: URL?) -> URL? {
            guard let url, url.scheme?.lowercased() == "https",
                  let host = url.host(percentEncoded: true)?.lowercased(), !host.isEmpty,
                  url.user == nil, url.password == nil,
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
            let port = parts.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? ""
            return URL(string: "https://\(host)\(port)/")
        }
    }

    struct Group: Identifiable {
        let id: String
        let name: String
        let sites: [Site]
    }

    private let defaults: UserDefaults
    private(set) var groups: [Group] = []
    private(set) var reviewed: Set<String>
    var selection: String? {
        didSet {
            if let selection { defaults.set(selection, forKey: Self.profileKey) }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reviewed = Set(defaults.stringArray(forKey: Self.marksKey) ?? [])
        selection = defaults.string(forKey: Self.profileKey)
    }

    func prepare(in library: Library, profiles: Set<String>? = nil) {
        let spaces = library.regularSpaces.filter { $0.id != Preferences.agentSpaceID }
        let byProfile = Dictionary(grouping: spaces, by: \.websiteProfileID)
        let names: [(UUID?, String)] = [(nil, "Default")] + library.settings.websiteProfiles.map { ($0.id, $0.name) }
        groups = names.compactMap { profile, name in
            let key = FavoriteProfileKey.key(for: profile)
            guard profiles?.contains(key) != false else { return nil }
            let owned = byProfile[profile] ?? []
            var origins = Set<URL>()
            var sites: [Site] = []
            @MainActor func add(_ url: URL?, in space: Space?) {
                guard let origin = Site.origin(url), origins.insert(origin).inserted else { return }
                let fingerprint = SHA256.hash(data: Data("\(key)\n\(origin.absoluteString)".utf8))
                sites.append(Site(id: Data(fingerprint).base64EncodedString(), origin: origin,
                                  profile: profile, spaceID: space?.id))
            }
            for item in library.sortedFavorites(for: profile) {
                for url in item.split?.layout.urls ?? [item.url] { add(url, in: owned.first) }
            }
            for space in owned {
                for tab in space.allTabs where !tab.isPrivate && tab.favoriteID == nil {
                    guard tab.websiteSessionProfileID == nil || tab.websiteSessionProfileID == profile else { continue }
                    add(tab.isPinned ? tab.pinnedHomeURL ?? tab.url : tab.url, in: space)
                }
            }
            return Group(id: key, name: name, sites: sites)
        }
        if selection == nil { selection = defaults.string(forKey: Self.profileKey) }
        if !groups.contains(where: { $0.id == selection }) {
            selection = groups.first(where: { !$0.sites.isEmpty })?.id ?? groups.first?.id
        }
    }

    func close() {
        groups.removeAll()
    }

    func mark(_ site: Site, reviewed value: Bool) {
        if value { reviewed.insert(site.id) } else { reviewed.remove(site.id) }
        defaults.set(Array(reviewed), forKey: Self.marksKey)
    }

    func reset() {
        reviewed.removeAll()
        defaults.removeObject(forKey: Self.marksKey)
    }

    func destination(for site: Site, in library: Library) -> Space? {
        guard site.profile == nil || library.settings.websiteProfiles.contains(where: { $0.id == site.profile }) else { return nil }
        return library.regularSpaces.first {
            (site.spaceID == nil || $0.id == site.spaceID) && $0.id != Preferences.agentSpaceID && $0.websiteProfileID == site.profile
        }
    }

    /// A profile can keep its Favourites after losing its last Space. Offer a draft only.
    func offerSpace(for group: Group, in library: Library) -> Bool {
        guard let site = group.sites.first, site.spaceID == nil, destination(for: site, in: library) == nil,
              site.profile == nil || library.settings.websiteProfiles.contains(where: { $0.id == site.profile }),
              let browser = library.windows.first(where: {
                  !$0.isPrivateWindow && !$0.isStandaloneWindow && !$0.currentSpace.isPrivate
                      && $0.draftSpace == nil && $0.nsWindow != nil
              }) else { return false }
        browser.presentSpaceCreation(name: group.name)
        browser.draftSpace?.websiteProfileID = site.profile
        browser.nsWindow?.makeKeyAndOrderFront(nil)
        return browser.draftSpace != nil
    }

    /// Revalidate the target at the click. Never fall back to a different profile or use link routing.
    func open(_ site: Site, in library: Library) -> Bool {
        guard let space = destination(for: site, in: library) else { return false }
        let windows = library.windows.filter { !$0.isPrivateWindow && !$0.isStandaloneWindow && $0.nsWindow != nil }
        guard let browser = windows.first else { return false }
        for window in windows {
            if let tab = space.today.first(where: {
                !$0.isPrivate && $0.favoriteID == nil && window.lists($0) && Site.origin($0.url) == site.origin
                    && ($0.url == site.origin || library.existingController(for: $0) != nil)
                    && ($0.websiteSessionProfileID == nil || $0.websiteSessionProfileID == site.profile)
            }) {
                window.select(tab)
                window.nsWindow?.makeKeyAndOrderFront(nil)
                return true
            }
        }
        // Keep the requested origin on the row while WebKit starts, including on an
        // offline first load. A second click during that interval reuses this tab.
        let tab = browser.newTab(url: site.origin, in: space, source: .link)
        if tab.url == nil { tab.url = site.origin }
        browser.nsWindow?.makeKeyAndOrderFront(nil)
        return true
    }
}

extension Library {
    func openSignInReview(profiles: Set<String>? = nil) {
        signInReview.prepare(in: self, profiles: profiles)
        openSignInReviewAction?()
    }
}

struct SignInReviewView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var pendingOnly = false
    @State private var confirmReset = false
    @State private var unavailable = false

    var body: some View {
        @Bindable var review = library.signInReview
        HSplitView {
            List(selection: $review.selection) {
                Section("Profiles") {
                    ForEach(review.groups) { group in
                        HStack {
                            Text(group.name).lineLimit(1).help(group.name)
                            Spacer()
                            let done = group.sites.count { review.reviewed.contains($0.id) }
                            Text("\(done)/\(group.sites.count)").font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }.tag(group.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 165, idealWidth: 198, maxWidth: 310, maxHeight: .infinity)

            Group {
                if let group = review.groups.first(where: { $0.id == review.selection }) {
                    detail(group, review: review)
                } else {
                    ContentUnavailableView("Choose a profile", systemImage: "person.crop.circle")
                }
            }
            .frame(minWidth: 490, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 690, minHeight: 440)
        .toolbar {
            ToolbarItem {
                Button("Reset Progress…", systemImage: "arrow.counterclockwise") { confirmReset = true }
                    .disabled(review.reviewed.isEmpty).help("Reset review progress on this Mac")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .confirmationDialog("Reset review progress for all profiles on this Mac?", isPresented: $confirmReset) {
            Button("Reset Progress", role: .destructive) { review.reset() }
        } message: { Text("Your sign-ins and saved passwords will stay unchanged.") }
        .alert("Site unavailable", isPresented: $unavailable) {
            Button("OK") {}
        } message: { Text("Open a regular Ark window and reopen the review to refresh your Spaces.") }
        .onChange(of: review.selection) { query = "" }
        .onDisappear {
            query = ""
            pendingOnly = false
            review.close()
        }
        .onExitCommand { dismiss() }
    }

    private func detail(_ group: SignInReview.Group, review: SignInReview) -> some View {
        let needsSpace = group.sites.first.map { $0.spaceID == nil && review.destination(for: $0, in: library) == nil } ?? false
        let visible = group.sites.filter {
            (!pendingOnly || !review.reviewed.contains($0.id)) && (query.isEmpty || $0.label.localizedCaseInsensitiveContains(query))
        }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(group.name).font(.title2.bold()).lineLimit(1).help(group.name)
                Text("Review HTTPS sites from your Favourites, pins and open tabs. Sign in if needed, then tick each site yourself. Ark saves your progress on this Mac.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if needsSpace {
                    HStack {
                        Text("Create a Space for this profile to open its Favourites.").fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("New Space…", systemImage: SpaceSymbolView.newSpaceIcon) {
                            unavailable = !review.offerSpace(for: group, in: library)
                        }
                    }.padding(.vertical, 4)
                }
                HStack(spacing: 12) {
                    TextField("Filter sites", text: $query).textFieldStyle(.roundedBorder)
                    Toggle("Remaining only", isOn: $pendingOnly).toggleStyle(.checkbox)
                }.padding(.top, 4)
            }.padding(18)
            Divider()
            List(visible) { site in
                HStack(spacing: 10) {
                    Toggle(isOn: Binding(get: { review.reviewed.contains(site.id) },
                                         set: { review.mark(site, reviewed: $0) })) {
                        Text(site.label).lineLimit(1).truncationMode(.middle)
                    }.toggleStyle(.checkbox).help("Mark \(site.label) as reviewed")
                    Spacer()
                    Button("Open Site") { unavailable = !review.open(site, in: library) }
                        .disabled(needsSpace)
                        .accessibilityLabel("Open \(site.label) in \(group.name)")
                        .help(site.origin.absoluteString)
                }.padding(.vertical, 4)
            }.listStyle(.inset).id(group.id)
                .overlay {
                    if group.sites.isEmpty {
                        ContentUnavailableView("No sites to review", systemImage: "globe")
                    } else if visible.isEmpty {
                        ContentUnavailableView(query.isEmpty ? "All sites reviewed" : "No matching sites",
                                               systemImage: query.isEmpty ? "checkmark.circle" : "magnifyingglass")
                    }
                }
        }
    }
}
