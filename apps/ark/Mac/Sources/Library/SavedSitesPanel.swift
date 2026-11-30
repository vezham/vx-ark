import SwiftUI
import AppKit
import BrowserCore
import Suggest

extension Browser {
    func toggleSavedSite() {
        guard let tab = currentTab, let saved = library.toggleSavedSite(tab, in: currentSpace) else {
            showToast("Open a regular web page to save it")
            return
        }
        showToast(saved ? "Saved for later" : "Removed from Saved")
    }
}

struct SavedSitesPanel: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        Group {
            if browser.currentSpace.isPrivate || browser.currentTab?.isPrivate == true {
                ContentUnavailableView("Saved Unavailable", systemImage: "hand.raised",
                                       description: Text("Open a regular Space to view saved pages."))
            } else if browser.library.savedSites.isEmpty {
                ContentUnavailableView("Nothing Saved", systemImage: "bookmark.square",
                                       description: Text("Save a page to find it here later."))
            } else {
                List(browser.library.savedSites) { site in
                    Button { browser.newTab(url: site.url, in: browser.currentSpace, source: .bookmark) } label: {
                        HStack(spacing: 8) {
                            FaviconView(url: site.url, size: 18, chip: true, letter: site.title, cacheOnly: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.title.isEmpty ? URLNormalizer.displayHost(site.url) : site.title).lineLimit(2)
                                Text(URLNormalizer.displayHost(site.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copy Address") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(site.url.absoluteString, forType: .string)
                        }
                        Button("Remove", role: .destructive) { browser.library.removeSavedSite(site.id) }
                    }
                }.listStyle(.plain)
            }
        }
    }
}
