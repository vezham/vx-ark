import SwiftUI
import Suggest

struct CustomSearchEditor: View {
    @Binding var engine: SearchEngine
    @State private var name = ""
    @State private var search = ""
    @State private var suggestions = ""

    var body: some View {
        DisclosureGroup("Custom search engine") {
            TextField("Engine name", text: $name)
            TextField("Search URL containing %s", text: $search)
            TextField("Suggestions URL containing %s (optional)", text: $suggestions)
            Button("Use custom engine") {
                if let configured { engine = configured }
            }
            .disabled(configured == nil)
        }
        .onAppear {
            if case .custom(let label, let primary, let endpoint) = engine {
                name = label
                search = primary.template
                suggestions = endpoint?.template ?? ""
            }
        }
    }

    private var configured: SearchEngine? {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = SearchShortcut(keyword: "search", template: search)
        guard !label.isEmpty, primary.isValid else { return nil }
        let endpoint = SearchShortcut(keyword: "suggest", template: suggestions)
        guard suggestions.isEmpty || (endpoint.isValid && endpoint.url(forQuery: "q")?.scheme == "https") else { return nil }
        return .custom(name: label, search: primary, suggestions: suggestions.isEmpty ? nil : endpoint)
    }
}
