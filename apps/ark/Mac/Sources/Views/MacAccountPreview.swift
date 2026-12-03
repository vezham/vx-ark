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
    }

    // Keep element references in an isolated world so a selection targets the same row
    // even if the provider replaces or reorders its list while the popover is open.
    @MainActor private static let world = WKContentWorld.world(name: "ArkSidebarAccountPreview")

    @MainActor
    func items(in view: WKWebView) async -> [Item] {
        let script = """
        if (location.protocol !== 'https:' || location.hostname !== host) return [];
        const mail = host === 'mail.google.com';
        const selector = mail ? 'tr.zA.zE, [role="row"].zE' : '[data-eventid]';
        const entries = new Map();
        const result = [];
        const seen = new Set();
        for (const node of document.querySelectorAll(selector)) {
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
            result.push({ id, title });
            if (result.length === 5) break;
        }
        globalThis.arkSidebarEntries = entries;
        return result;
        """
        guard let rows = try? await view.callAsyncJavaScript(script, arguments: ["host": rawValue], in: nil,
                                                            contentWorld: Self.world) as? [[String: String]] else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"], let title = row["title"] else { return nil }
            return Item(id: id, title: title)
        }
    }

    @MainActor
    func open(_ item: Item, in view: WKWebView) async -> Bool {
        let script = """
        const entry = globalThis.arkSidebarEntries?.get(id);
        if (!entry || location.protocol !== 'https:' || location.hostname !== host ||
            entry.url !== location.href || !entry.node.isConnected || !entry.node.checkVisibility()) return false;
        const node = entry.node;
        if (node.closest('[aria-hidden="true"]') || node.getAttribute('data-eventid') !== entry.eventID) return false;
        const mail = host === 'mail.google.com';
        if (mail && !node.matches('tr.zA.zE, [role="row"].zE')) return false;
        const label = mail ? node.querySelector('.bog, [data-thread-id]')?.textContent : node.getAttribute('aria-label') || node.innerText;
        if (label?.trim().replace(/\\s+/g, ' ').slice(0, 240) !== entry.title) return false;
        node.click();
        return true;
        """
        return (try? await view.callAsyncJavaScript(script, arguments: ["host": rawValue, "id": item.id],
                                                    in: nil, contentWorld: Self.world) as? Bool) == true
    }
}

struct MacAccountPreviewList: View {
    let provider: MacAccountPreview
    let items: [MacAccountPreview.Item]
    let open: (MacAccountPreview.Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(provider.name).font(.headline)
            Text(provider.heading).font(.caption).foregroundStyle(.secondary)
            if items.isEmpty {
                Text(provider == .gmail ? "No unread messages visible in the open tab" : "No events visible in the open tab")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                Button { open(item) } label: {
                    Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
