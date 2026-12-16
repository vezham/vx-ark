import SwiftUI
import VxBrand

/// Apps supply the notices for the dependencies they actually ship.
public struct VxCreditsView: View {
    public struct Notice: Identifiable, Sendable {
        public let title: String
        public let text: String
        public var id: String { title }

        public init(title: String, text: String) {
            self.title = title
            self.text = text
        }
    }

    private let introduction: String?
    private let notices: [Notice]

    public init(introduction: String? = nil, notices: [Notice]) {
        self.introduction = introduction
        self.notices = notices
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Credits").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    if let introduction { Text(introduction) }
                }
                if !notices.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Third-party licences").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        ForEach(notices) { notice in
                            Divider()
                            DisclosureGroup {
                                Text(verbatim: notice.text)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 8)
                            } label: {
                                Text(notice.title).font(.headline)
                            }
                        }
                        Divider()
                    }
                }
                Text(verbatim: Vezham.copyright)
                    .font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(28)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}
