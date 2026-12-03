import WebKit

/// An in-memory supplement to WebKit's history state, consumed on a duplicated tab's first load.
@MainActor
final class DuplicatedPageDraft {
    private let url: URL
    private weak var store: WKWebsiteDataStore?
    private let capture: Task<String?, Never>

    init?(source: WKWebView, url: URL?) {
        guard let url, url == source.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        self.url = url
        store = source.configuration.websiteDataStore
        capture = Task {
            let result = try? await source.callAsyncJavaScript(Self.fields, arguments: ["address": url.absoluteString, "snapshot": NSNull()],
                                                               in: nil, contentWorld: .defaultClient)
            return result as? String
        }
    }

    func restore(in destination: WKWebView, at loadedURL: URL) {
        guard loadedURL == url, destination.configuration.websiteDataStore === store else { return }
        Task {
            guard let snapshot = await capture.value, destination.url == url, !destination.isLoading else { return }
            _ = try? await destination.callAsyncJavaScript(Self.fields, arguments: ["address": url.absoluteString, "snapshot": snapshot],
                                                           in: nil, contentWorld: .defaultClient)
        }
    }

    // Use the same field identities on both pages. Only transfer edited, ordinary text controls.
    // A changed document, an autofill field or a new edit in the copy takes precedence.
    private static let fields = """
        if (location.href !== address) return null;
        const drafts = snapshot === null ? null : JSON.parse(snapshot);
        const edits = [];
        const fields = document.querySelectorAll('textarea, input');
        const candidates = drafts ?? fields;
        let budget = 1024 * 1024;
        for (let i = 0; i < candidates.length; i++) {
            const saved = drafts?.[i];
            const index = saved?.index ?? i;
            const field = fields[index];
            if (!field || !['textarea', 'text', 'search'].includes(field.type) ||
                field.disabled || field.readOnly) continue;
            if ((field.autocomplete && field.autocomplete !== 'on') || field.form?.autocomplete === 'off' ||
                field.form?.querySelector('input[type="password"]')) continue;
            if ((!saved && field.value === field.defaultValue) || !field.getClientRects().length) continue;
            const identity = JSON.stringify([field.type, field.id, field.name, field.form?.id ?? '',
                                             field.form?.getAttribute('action') ?? '', field.getAttribute('aria-label')]);
            if (saved) {
                if (saved.identity === identity && field.defaultValue === saved.initial &&
                    field.value === field.defaultValue) field.value = saved.value;
            } else {
                const size = field.value.length + field.defaultValue.length + identity.length;
                if (size > budget) continue;
                budget -= size;
                edits.push({index, identity, initial: field.defaultValue, value: field.value});
            }
        }
        return edits.length ? JSON.stringify(edits) : null;
        """
}
