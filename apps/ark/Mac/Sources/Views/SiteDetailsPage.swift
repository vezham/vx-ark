import SwiftUI
import WebKit
import BrowserCore
import BrowserEngine
import WebKitEngine

struct SiteDetailsPage: View {
    @Environment(Browser.self) private var browser
    let tab: BrowserTab
    let site: URL
    @State private var zoom = 1.0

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
            Section("Permissions") {
                let saved = browser.library.sitePermissions(for: host, isPrivate: tab.isPrivate)
                let media = SiteMediaPermission(saved: saved)
                Picker("Camera and microphone", selection: Binding(get: { media }, set: { choice in
                    for permission in [EnginePermission.camera, .microphone, .cameraAndMicrophone] {
                        browser.library.setSitePermission(permission.rawValue, choice.value, for: host, isPrivate: tab.isPrivate)
                    }
                })) {
                    if media == .mixed { Text("Mixed").tag(SiteMediaPermission.mixed) }
                    ForEach(SiteMediaPermission.choices, id: \.self) { Text($0.title).tag($0) }
                }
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
            Section("Site data") {
                HStack {
                    Button("Clear Cache") { clear(cookies: false) }
                    Button("Clear Cookies") { clear(cookies: true) }
                }
                .disabled(!(browser.library.engine(for: tab, url: site) is WebKitEngine))
            }
            Section {
                Button("Privacy Settings…") { browser.library.openSettings(pane: "privacy") }
            }
        }
        .formStyle(.grouped)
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

    private func clear(cookies: Bool) {
        guard let engine = browser.library.engine(for: tab, url: site) as? WebKitEngine else { return }
        let store = engine.websiteDataStore(for: browser.library.browsingProfile(for: tab))
        Task {
            await Self.clearData(in: store, host: host, cookies: cookies)
            browser.showToast(cookies ? "Cookies cleared for " + host : "Cache cleared for " + host)
        }
    }

    static func clearData(in store: WKWebsiteDataStore, host: String, cookies: Bool) async {
        if cookies {
            let jar = store.httpCookieStore
            for cookie in await jar.allCookies() {
                let domain = cookie.domain.lowercased()
                if host == domain || (domain.hasPrefix(".") && (host == String(domain.dropFirst()) || host.hasSuffix(domain))) {
                    await jar.deleteCookie(cookie)
                }
            }
        } else {
            let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            let records = await store.dataRecords(ofTypes: types).filter {
                let domain = $0.displayName.lowercased()
                return host == domain || host.hasSuffix("." + domain)
            }
            await store.removeData(ofTypes: types, for: records)
        }
    }
}
