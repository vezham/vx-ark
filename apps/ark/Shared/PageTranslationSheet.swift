import BrowserCore
import SwiftUI
@preconcurrency import Translation

struct PageTranslationSheet: View {
    let page: ArkPageTranslation
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ArkPageTranslation.targetKey) private var target = Locale.preferredLanguages.first ?? "en"
    @State private var languages: [String] = []
    @State private var preparation: TranslationSession.Configuration?
    @State private var preparationError = ""

    var body: some View {
        Form {
            Picker("Translate into", selection: $target) {
                ForEach(languages.contains(target) ? languages : [target] + languages, id: \.self) { code in
                    Text(Locale.current.localizedString(forIdentifier: code) ?? code).tag(code)
                }
            }
            .disabled(page.canRestore || preparation != nil)
            if page.canRestore {
                Button("Show Original") { page.restore() }
            } else {
                Button("Translate Page") { preparationError = ""; page.start(language: target) }
                    .disabled(preparation != nil)
                if let source = page.sourceCode {
                    Button("Prepare Languages") {
                        preparationError = ""
                        preparation = .init(source: .init(identifier: source), target: .init(identifier: target))
                    }
                    .disabled(preparation != nil)
                }
            }
            if let source = page.sourceCode {
                Toggle(page.isPrivate ? "Always translate this language in this tab" : "Always translate this language",
                       isOn: Binding(get: { page.alwaysTranslates(source) },
                                     set: { page.setAlwaysTranslate(source, enabled: $0) }))
            }
            if !page.status.isEmpty { Text(page.status) }
            if !preparationError.isEmpty { Text(preparationError) }
            Button("Done") { dismiss() }
        }
        .padding()
        .task {
            languages = await Self.supportedCodes().sorted {
                (Locale.current.localizedString(forIdentifier: $0) ?? $0)
                    .localizedStandardCompare(Locale.current.localizedString(forIdentifier: $1) ?? $1) == .orderedAscending
            }
        }
        .translationTask(preparation) { session in
            guard preparation != nil else { return }
            do {
                try await session.prepareTranslation()
                try Task.checkCancellation()
                page.start(language: target)
            } catch { preparationError = error.localizedDescription }
            preparation = nil
        }
    }

    private nonisolated static func supportedCodes() async -> [String] {
        await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
    }

}
