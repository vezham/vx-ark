import SwiftUI

public struct CollectionShareMenu: View {
    private let title: LocalizedStringKey
    private let archive: SpaceLinkArchive
    private let shareLink: () -> Void

    public init(_ title: LocalizedStringKey, archive: SpaceLinkArchive, shareLink: @escaping () -> Void) {
        self.title = title
        self.archive = archive
        self.shareLink = shareLink
    }

    public var body: some View {
        Menu(title, systemImage: "square.and.arrow.up") {
            // Keep publishing unavailable until it no longer requires a service URL and publisher key.
            Button("Share as Link…", systemImage: "link", action: shareLink)
                .disabled(true)
            ShareLink(item: archive, preview: SharePreview(archive.name)) {
                Label("Share as File…", systemImage: "doc")
            }
        }
    }
}
