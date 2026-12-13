import SwiftUI
import WebKit

/// Reads only the open page. Hovering never wakes a tab or starts a provider request.
enum MacAccountPreview: String {
    case gmail = "mail.google.com"
    case calendar = "calendar.google.com"

    var name: String { self == .gmail ? "Gmail" : "Google Calendar" }
    var heading: String { self == .gmail ? "Unread messages" : "Calendar events" }

    struct Item: Identifiable {
        let id: String
        let title: String
        let meetingURL: URL?
    }

    // Keep element references in an isolated world so a selection targets the same row
    // even if the provider replaces or reorders its list while the popover is open.
    @MainActor private static let world = WKContentWorld.world(name: "ArkSidebarAccountPreview")

    // Calendar event rows may contain unrelated links or nested event rows.
    private static let meetingLink = """
    function eventDetailTitle(node) {
        if (node.matches('[role="dialog"]')) return node.querySelector('[role="heading"], h1, h2')?.textContent?.trim();
        if (node === document.body && /[/]eventedit[/][^/]+[/]?$/.test(location.pathname))
            return node.querySelector('input[aria-label="Title"], input[placeholder="Add title"]')?.value?.trim();
        return null;
    }
    function meetingLink(node, detail = false) {
        const links = node.matches('a[href]') ? [node] : node.querySelectorAll('a[href]');
        for (const link of links) {
            if (!link.checkVisibility() || link.closest('[aria-hidden="true"], [contenteditable="true"]')) continue;
            if (!detail && link.closest('[data-eventid]') !== node) continue;
            if (detail && (link.closest('[data-eventid]') || link.closest('[role="dialog"]') !== node.closest('[role="dialog"]'))) continue;
            const url = URL.parse(link.href);
            if (!url || url.username || url.password) continue;
            if (url.origin === 'https://meet.google.com' &&
                /^[/][a-z]{3}-[a-z]{4}-[a-z]{3}[/]?$/.test(url.pathname)) return url.href;
            const zoomHost = url.hostname === 'zoom.us' || url.hostname.endsWith('.zoom.us');
            if (zoomHost && url.protocol === 'https:' && !url.port &&
                /^[/]j[/][0-9]{9,11}[/]?$/.test(url.pathname)) return url.href;
            if (url.origin === 'https://teams.microsoft.com') {
                const shortMeeting = /^[/]meet[/][0-9]+[/]?$/.test(url.pathname);
                const invitation = /^[/]l[/]meetup-join[/]19(?::|%3a)meeting_[a-z0-9_+=%-]+(?:@|%40)thread[.](?:v2|skype)[/]0[/]?$/i.test(url.pathname);
                if (shortMeeting || invitation) return url.href;
            }
        }
        return '';
    }
    """

    @MainActor
    func items(in view: WKWebView) async -> [Item] {
        let script = """
        if (location.protocol !== 'https:' || location.hostname !== host) return [];
        \(Self.meetingLink)
        const mail = host === 'mail.google.com';
        const selector = mail ? 'tr.zA.zE, [role="row"].zE' : '[data-eventid]';
        const entries = new Map();
        const result = [];
        const seen = new Set();
        if (!mail) {
            // Calendar renders the conference link in the opened event, outside its schedule row.
            for (const node of [...document.querySelectorAll('[role="dialog"]'), document.body]) {
                const title = eventDetailTitle(node);
                if (!title || !node.checkVisibility() || node.closest('[aria-hidden="true"]')) continue;
                const meeting = meetingLink(node, true);
                if (!meeting) continue;
                const id = crypto.randomUUID();
                entries.set(id, { node, title, detail: true, url: location.href });
                result.push({ id, title, meeting });
                break;
            }
        }
        // While viewing one meeting, the schedule underneath its editor can still be in the DOM.
        const rows = result.length ? [] : document.querySelectorAll(selector);
        for (const node of rows) {
            if (!node.checkVisibility() || node.closest('[aria-hidden="true"]')) continue;
            const label = mail ? node.querySelector('.bog, [data-thread-id]')?.textContent
                               : node.getAttribute('aria-label') || node.innerText;
            const title = label?.trim().replace(/\\s+/g, ' ').slice(0, 240);
            if (!title) continue;
            const eventID = node.getAttribute('data-eventid');
            if (eventID && seen.has(eventID)) continue;
            if (eventID) seen.add(eventID);
            const id = crypto.randomUUID();
            entries.set(id, { node, eventID, title, url: location.href });
            result.push({ id, title, meeting: mail ? '' : meetingLink(node) });
            if (result.length === 5) break;
        }
        globalThis.arkSidebarEntries = entries;
        return result;
        """
        guard let rows = try? await view.callAsyncJavaScript(script, arguments: ["host": rawValue], in: nil,
                                                            contentWorld: Self.world) as? [[String: String]] else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"], let title = row["title"] else { return nil }
            return Item(id: id, title: title, meetingURL: row["meeting"].flatMap { $0.isEmpty ? nil : URL(string: $0) })
        }
    }

    @MainActor
    func open(_ item: Item, in view: WKWebView) async -> Bool {
        await activate(item, in: view, meeting: "")
    }

    @MainActor
    func currentMeeting(for item: Item, in view: WKWebView) async -> URL? {
        guard self == .calendar, let url = item.meetingURL,
              await activate(item, in: view, meeting: url.absoluteString) else { return nil }
        return url
    }

    @MainActor
    private func activate(_ item: Item, in view: WKWebView, meeting: String) async -> Bool {
        let script = """
        \(Self.meetingLink)
        const entry = globalThis.arkSidebarEntries?.get(id);
        if (!entry || location.protocol !== 'https:' || location.hostname !== host ||
            entry.url !== location.href || !entry.node.isConnected || !entry.node.checkVisibility()) return false;
        const node = entry.node;
        if (node.closest('[aria-hidden="true"]')) return false;
        if (entry.detail) {
            return host === 'calendar.google.com' && eventDetailTitle(node) === entry.title &&
                (!meeting || meetingLink(node, true) === meeting);
        }
        if (node.getAttribute('data-eventid') !== entry.eventID) return false;
        const mail = host === 'mail.google.com';
        if (mail && !node.matches('tr.zA.zE, [role="row"].zE')) return false;
        const label = mail ? node.querySelector('.bog, [data-thread-id]')?.textContent : node.getAttribute('aria-label') || node.innerText;
        if (label?.trim().replace(/\\s+/g, ' ').slice(0, 240) !== entry.title) return false;
        if (meeting) return !mail && meetingLink(node) === meeting;
        node.click();
        return true;
        """
        return (try? await view.callAsyncJavaScript(script, arguments: ["host": rawValue, "id": item.id, "meeting": meeting],
                                                    in: nil, contentWorld: Self.world) as? Bool) == true
    }
}

struct MacAccountPreviewList: View {
    let provider: MacAccountPreview
    let address: String?
    let items: [MacAccountPreview.Item]
    let join: (MacAccountPreview.Item) -> Void
    let open: (MacAccountPreview.Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(provider.name).font(.headline)
            if let address { Text(verbatim: address).font(.caption).foregroundStyle(.secondary) }
            Text(provider.heading).font(.caption).foregroundStyle(.secondary)
            if items.isEmpty {
                Text(provider == .gmail ? "No unread messages visible in the open tab" : "No events visible in the open tab")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack {
                    Button { open(item) } label: {
                        Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }.buttonStyle(.plain)
                    if item.meetingURL != nil {
                        Button("Join") { join(item) }
                            .accessibilityLabel("Join " + item.title)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
