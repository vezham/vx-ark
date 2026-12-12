import SwiftUI
import WebKit
import BrowserCore
import BrowserEngine
import WebKitEngine

struct SitePermissionPicker: View {
    @Environment(Browser.self) private var browser
    let title: LocalizedStringKey
    let permission: EnginePermission
    let host: String
    let tab: BrowserTab

    init(_ title: LocalizedStringKey, _ permission: EnginePermission, host: String, tab: BrowserTab) {
        self.title = title
        self.permission = permission
        self.host = host
        self.tab = tab
    }

    var body: some View {
        Picker(title, selection: Binding<Bool?>(get: {
            browser.library.sitePermissions(for: host, isPrivate: tab.isPrivate)[permission.rawValue]
        }, set: { choice in
            browser.library.setSitePermission(permission.rawValue, choice, for: host, isPrivate: tab.isPrivate)
        })) {
            Text("Ask").tag(nil as Bool?)
            Text("Allow").tag(Optional(true))
            Text("Block").tag(Optional(false))
        }
    }
}

struct SiteDetailsPage: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let site: URL
    @State private var zoom = 1.0
    @State private var usage: SiteUsage?
    @State private var confirmingDeletion = false
    @State private var clearing = false

    private var store: WKWebsiteDataStore? {
        let library = browser.library
        let engine = library.engine(for: tab, url: site) as? WebKitEngine
        return engine?.websiteDataStore(for: library.browsingProfile(for: tab))
    }

    private static func origin(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        if url.port != (scheme == "https" ? 443 : 80) { parts.port = url.port }
        return parts.url
    }

    static func address(for url: URL) -> URL? {
        guard let site = origin(url) else { return nil }
        var route = URLComponents()
        route.scheme = "ark"
        route.host = "settings"
        route.path = "/content/siteDetails"
        route.queryItems = [URLQueryItem(name: "site", value: site.absoluteString)]
        return route.url
    }

    static func site(for url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "ark", url.host?.lowercased() == "settings",
              url.path == "/content/siteDetails",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "site" })?.value,
              let target = URL(string: value) else { return nil }
        return origin(target)
    }

    private var host: String { site.host ?? "" }
    private var siteTabs: [BrowserTab] {
        browser.library.space(containing: tab)?.allTabs.filter { $0.url?.host?.lowercased() == host } ?? []
    }

    var body: some View {
        Form {
            Section {
                Text("Site settings for " + host).font(.title2.bold())
                Text(verbatim: site.absoluteString).foregroundStyle(.secondary)
            }
            Section("Usage") {
                if let store {
                    HStack {
                        if let usage {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(usage.summary)
                                if usage.bytes == nil {
                                    Text("Open the site in this profile to check its storage estimate, if available.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Spacer()
                        Button("Delete Data…", role: .destructive) { confirmingDeletion = true }
                            .disabled(usage == nil || clearing)
                            .confirmationDialog("Delete website data for \(usage?.domain ?? host)?",
                                                isPresented: $confirmingDeletion) {
                                Button("Delete Data", role: .destructive) { clear(.all, in: store) }
                            } message: {
                                Text("WebKit groups data by domain. Deleting cookies, storage and cache for this domain and its subdomains may sign you out in this profile.")
                            }
                    }
                    HStack {
                        Button("Clear Cache") { clear(.cache, in: store) }
                        Button("Clear Cookies") { clear(.cookies, in: store) }
                    }
                    .disabled(clearing)
                } else {
                    Text("Usage unavailable for this browser engine.").foregroundStyle(.secondary)
                }
            }
            Section("Permissions") {
                let saved = browser.library.sitePermissions(for: host, isPrivate: tab.isPrivate)
                SitePermissionPicker("Camera", .camera, host: host, tab: tab)
                SitePermissionPicker("Microphone", .microphone, host: host, tab: tab)
                if tab.isPrivate || !WebKitEngine.siteNotificationsEnabled {
                    LabeledContent("Notifications", value: tab.isPrivate ? "Off in Private Browsing" : "Off in Privacy Settings")
                } else {
                    SitePermissionPicker("Notifications", .notifications, host: host, tab: tab)
                }
                LabeledContent("Screen sharing", value: "Ask every time")
                let answers = TabController.openAppAnswers(saved)
                ForEach(answers.keys.sorted(), id: \.self) { scheme in
                    Picker("Open in " + TabController.appName(forScheme: scheme), selection: Binding(get: { answers[scheme] }, set: {
                        TabController.setOpenAppAnswer($0, in: browser.library, host: host, scheme: scheme, isPrivate: tab.isPrivate)
                    })) {
                        Text("Ask").tag(nil as Bool?)
                        Text("Always Open").tag(Optional(true))
                        Text("Don’t Open").tag(Optional(false))
                    }
                }
                Button("Reset Permissions") {
                    browser.library.forgetPermissions(for: host, isPrivate: tab.isPrivate)
                }
                .disabled(saved.isEmpty)
            }
            Section("Content") {
                Toggle("Block ads and trackers", isOn: Binding(get: {
                    browser.settings.blockContent && !browser.settings.blockingDisabled(for: host)
                }, set: { _ in browser.toggleBlocking(forHost: host, reload: siteTabs) }))
                .disabled(!browser.settings.blockContent)
            }
            Section("Appearance") {
                LabeledContent("Page zoom") {
                    Button("−") { changeZoom(-1) }.accessibilityLabel("Zoom Out").disabled(zoom <= 0.5)
                    Text("\(Int((zoom * 100).rounded()))%").monospacedDigit()
                    Button("+") { changeZoom(1) }.accessibilityLabel("Zoom In").disabled(zoom >= 3)
                    Button("Reset") { changeZoom(0) }
                }.disabled(tab.isPrivate && siteTabs.isEmpty)
            }
            Section {
                Button("Privacy Settings…") { browser.library.openSettings(pane: "privacy") }
            }
        }
        .formStyle(.grouped)
        .task(id: browser.library.browsingProfile(for: tab)) {
            usage = nil
            confirmingDeletion = false
            if let store { await refreshUsage(in: store) }
        }
        .onAppear { zoom = tab.isPrivate ? siteTabs.first?.pageZoom ?? PageZoom.defaultFactor : PageZoom.factor(for: host) }
    }

    private func changeZoom(_ direction: Int) {
        if tab.isPrivate {
            guard let source = siteTabs.first else { return }
            let controller = browser.controller(for: source)
            controller.zoom(by: direction)
            zoom = source.pageZoom
        } else {
            zoom = PageZoom.adjusted(PageZoom.factor(for: host), direction: direction)
            PageZoom.remember(zoom, for: host)
            for source in siteTabs { browser.library.existingController(for: source)?.refreshZoom(for: source.url) }
        }
    }

    struct SiteUsage {
        let domain: String
        let cookies: Int
        let bytes: Int64?

        var summary: String {
            let count = cookies == 1 ? "1 cookie" : "\(cookies) cookies"
            guard let bytes else { return count + " · Storage estimate unavailable" }
            let amount = bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return "\(count) · Estimated storage \(amount)"
        }
    }

    private func refreshUsage(in store: WKWebsiteDataStore) async {
        // Only consult an already-loaded page with the exact origin in this profile.
        // A settings page should never initiate a network request to the site.
        let web = siteTabs.compactMap { browser.library.existingController(for: $0)?.page.view as? WKWebView }
            .first { $0.url.flatMap(Self.origin) == site && $0.configuration.websiteDataStore === store }
        let result = await Self.measure(in: store, site: site, web: web)
        guard !Task.isCancelled, self.store === store else { return }
        usage = result
    }

    static func measure(in store: WKWebsiteDataStore, site: URL, web: WKWebView?) async -> SiteUsage {
        let host = site.host?.lowercased() ?? ""
        let cookies = await store.httpCookieStore.allCookies().filter { matches($0, host: host) }
        let records = await records(in: store, host: host, types: WKWebsiteDataStore.allWebsiteDataTypes())
        let domain = records.first?.displayName ?? host
        var bytes: Int64?
        // Public WKWebsiteDataRecord exposes data types only. WebKit's estimate can
        // omit localStorage. Use its UTF-8 payload as a floor without double counting.
        // Only the byte count leaves the isolated world.
        if let web, web.configuration.websiteDataStore === store, web.url.flatMap(origin) == site,
           let result = try? await web.callAsyncJavaScript("""
               if (location.origin !== originName) return null;
               let estimate = null;
               try { estimate = (await navigator.storage.estimate()).usage; } catch {}
               try {
                   const encoder = new TextEncoder();
                   let size = 0;
                   for (let i = 0; i < localStorage.length; i++) {
                       const key = localStorage.key(i);
                       size += encoder.encode(key).byteLength + encoder.encode(localStorage.getItem(key)).byteLength;
                   }
                   if (size > 0) return Math.max(size, estimate ?? 0);
               } catch {}
               return estimate;
               """, arguments: ["originName": site.absoluteString], in: nil, contentWorld: .defaultClient) as? NSNumber,
           result.int64Value >= 0, web.url.flatMap(origin) == site {
            bytes = result.int64Value
        }
        return SiteUsage(domain: domain, cookies: cookies.count, bytes: bytes)
    }

    private enum Removal { case cookies, cache, all }

    private func clear(_ kind: Removal, in store: WKWebsiteDataStore) {
        guard !clearing else { return }
        clearing = true
        let domain = usage?.domain ?? host
        Task {
            defer { clearing = false }
            if kind == .all {
                await Self.deleteData(in: store, domain: domain)
            } else {
                await Self.clearData(in: store, host: host, cookies: kind == .cookies)
            }
            guard self.store === store else { return }
            await refreshUsage(in: store)
            switch kind {
            case .all: browser.showToast("Website data deleted for " + domain)
            case .cookies: browser.showToast("Cookies cleared for " + host)
            case .cache: browser.showToast("Cache cleared for " + host)
            }
        }
    }

    static func deleteData(in store: WKWebsiteDataStore, domain: String) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let matches = await store.dataRecords(ofTypes: types).filter { $0.displayName.lowercased() == domain.lowercased() }
        await store.removeData(ofTypes: types, for: matches)
    }

    private static func matches(_ cookie: HTTPCookie, host: String) -> Bool {
        let domain = cookie.domain.lowercased()
        return host == domain || (domain.hasPrefix(".") && (host == String(domain.dropFirst()) || host.hasSuffix(domain)))
    }

    private static func records(in store: WKWebsiteDataStore, host: String, types: Set<String>) async -> [WKWebsiteDataRecord] {
        await store.dataRecords(ofTypes: types).filter {
            let domain = $0.displayName.lowercased()
            return !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
        }
    }

    static func clearData(in store: WKWebsiteDataStore, host: String, cookies: Bool) async {
        if cookies {
            let jar = store.httpCookieStore
            for cookie in await jar.allCookies() where matches(cookie, host: host) {
                await jar.deleteCookie(cookie)
            }
        } else {
            let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            let records = await records(in: store, host: host, types: types)
            await store.removeData(ofTypes: types, for: records)
        }
    }
}
