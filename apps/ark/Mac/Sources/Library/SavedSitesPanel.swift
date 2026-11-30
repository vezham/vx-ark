import SwiftUI
import AppKit
import BrowserCore
import Suggest

extension Browser {
    func toggleSavedSite() {
        guard let tab = currentTab, let result = library.toggleSavedSite(tab, in: currentSpace) else {
            showToast("Open a regular web page to save it")
            return
        }
        showToast(result.saved ? "Saved for later" : "Removed from Saved")
        guard result.saved, let url = tab.url, let page = library.existingController(for: tab)?.page else { return }
        Task { @MainActor [weak self, weak tab] in
            guard let image = await page.snapshot(), let self, let tab, !tab.isPrivate, tab.url == url,
                  self.library.savedSites.contains(where: { $0.id == result.id }) else { return }
            let scale = min(1, 480 / CGFloat(max(image.width, image.height)))
            let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let preview = context.makeImage(),
                  let data = NSBitmapImageRep(cgImage: preview).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return }
            await self.library.savePreview(data, for: result.id)
        }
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
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                                if let image = browser.library.savedPreviewImages[site.id] {
                                    Image(nsImage: image).resizable().scaledToFill()
                                } else {
                                    FaviconView(url: site.url, size: 18, chip: true, letter: site.title, cacheOnly: true)
                                }
                            }
                            .frame(width: 56, height: 42).clipShape(.rect(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.title.isEmpty ? URLNormalizer.displayHost(site.url) : site.title).lineLimit(2)
                                HStack(spacing: 5) {
                                    Text(URLNormalizer.displayHost(site.url)).lineLimit(1)
                                    if site.isRead == true { Text("Read") }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .task(id: site.id) { await browser.library.loadSavedPreview(site.id) }
                    .contextMenu {
                        Button(site.isRead == true ? "Mark Unread" : "Mark Read") {
                            browser.library.setSavedRead(site.id, read: site.isRead != true)
                        }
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
