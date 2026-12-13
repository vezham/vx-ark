import SwiftUI

enum ReaderAppearance: String, CaseIterable {
    case automatic, light, dark

    static let key = "reader.appearance"

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    #if os(macOS)
    var viewAppearance: NSAppearance? {
        switch self {
        case .automatic: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
    #else
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .automatic: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
    #endif
}

struct ReaderAppearanceMenu: View {
    @Binding var appearance: ReaderAppearance

    var body: some View {
        Menu {
            Picker("Reader Appearance", selection: $appearance) {
                ForEach(ReaderAppearance.allCases, id: \.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        } label: {
            Label("Reader Appearance", systemImage: "circle.lefthalf.filled")
        }
        #if os(macOS)
        .chromeHint("Reader Appearance")
        #else
        .help("Reader Appearance")
        #endif
    }
}
