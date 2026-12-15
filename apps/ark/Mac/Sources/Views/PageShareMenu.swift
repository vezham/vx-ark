import AppKit
import SwiftUI
import BrowserCore

/// A page shares its URL. A split shares the ordered links together, without uploading a collection.
struct PageShareMenu: View {
    let urls: [URL]
    var isSplit = false

    var body: some View {
        let links = urls.filter(SpaceLinkArchive.Link.isSafeWebURL)
        if !links.isEmpty {
            Menu(isSplit ? "Share Split View" : "Share") {
                PageShareDestinations(links: links)
            }
        }
    }
}

struct PageShareDestinations: View {
    let links: [URL]

    var body: some View {
        // The standard picker opens a second popover. Only the service list lets
        // a SwiftUI context menu show installed destinations directly inline.
        if let first = links.first {
            let items: [Any] = links.count == 1 ? [first] : [links.map(\.absoluteString).joined(separator: "\n")]
            let readingList = NSSharingService(named: .addToSafariReadingList)?.title
            let services = NSSharingService.sharingServices(forItems: items).filter { $0.title != readingList }
            if services.isEmpty {
                Text("No sharing services available").disabled(true)
            } else {
                ForEach(services, id: \.self) { service in
                    Button {
                        service.perform(withItems: items)
                    } label: {
                        Label { Text(verbatim: service.title) } icon: {
                            Image(nsImage: service.image).resizable().frame(width: 16, height: 16)
                        }
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }
}
