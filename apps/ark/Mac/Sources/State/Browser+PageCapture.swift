import AppKit
import BrowserCore
import BrowserEngine
import UniformTypeIdentifiers
import WebKit

extension Browser {
    /// Captures the current non-private page into a local Easel card without going through the clipboard.
    func captureCurrentPage(toEasel boardID: UUID, openAfter: Bool = false) {
        guard !isCapturingPage, let tab = currentTab, !tab.isPrivate, let url = tab.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        guard let webView = currentController?.page.view as? WKWebView, webView.window != nil else {
            showToast("Couldn’t capture this page")
            return
        }
        let profile = library.browsingProfile(for: tab)

        isCapturingPage = true
        Task {
            defer { isCapturingPage = false }
            let pdf = try? await webView.pdf(configuration: WKPDFConfiguration())
            guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
            guard let pdf else {
                showToast("Couldn’t capture this page")
                return
            }
            let png = await PageCaptureImage.png(from: pdf, backingScale: webView.window?.backingScaleFactor ?? 1)
            guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
            guard let png, library.easels.addImage(png, title: tab.title.isEmpty ? (url.host() ?? "Capture") : tab.title, to: boardID) else {
                showToast("Couldn’t add this capture to Easel")
                return
            }
            showToast("Page added to Easel")
            if openAfter { openLibrary("easels") }
        }
    }

    func capturePageToEasel() {
        guard !isCapturingPage, let tab = currentTab, !tab.isPrivate,
              let url = tab.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        guard let boardID = library.easels.preferredBoard?.id ?? library.easels.addBoard()?.id else {
            showToast("Couldn’t create an Easel")
            return
        }
        captureCurrentPage(toEasel: boardID, openAfter: true)
    }

    func captureVisiblePage(markup: Bool = false, portrait: Bool = false) {
        guard !isCapturingPage, let tab = currentTab, let url = tab.url,
              let web = currentController?.page.view as? WKWebView else { return }
        isCapturingPage = true
        Task {
            defer { isCapturingPage = false }
            let snapshot = try? await web.takeSnapshot(configuration: nil)
            guard currentTab === tab, tab.url == url, currentController?.page.view === web else { return }
            guard let source = snapshot?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                showToast("Couldn’t capture this window")
                return
            }
            let image = portrait ? portraitCapture(source, scale: web.window?.backingScaleFactor ?? 1) : source
            guard let image, let png = await PageCaptureImage.png(from: image) else { showToast("Couldn’t capture this window"); return }
            guard currentTab === tab, tab.url == url, currentController?.page.view === web else { return }
            await finishCapture(png, markup: markup, save: false, window: web.window, isPrivate: tab.isPrivate,
                                to: .general, confirmation: "Visible page copied")
        }
    }

    private func portraitCapture(_ page: CGImage, scale: CGFloat) -> CGImage? {
        let margin = Int((24 * scale).rounded())
        let width = page.width + 2 * margin
        let height = page.height + 2 * margin
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let dark = nsWindow?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = SpacePalette.surface(for: currentSpace, dark: dark).color
        let neutral = dark ? NSColor.darkGray : NSColor.white
        let start = tint.blended(withFraction: 0.35, of: neutral) ?? tint
        if let gradient = CGGradient(colorsSpace: rgb, colors: [start.cgColor, tint.cgColor] as CFArray, locations: nil) {
            canvas.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        let rect = CGRect(x: margin, y: margin, width: page.width, height: page.height)
        let border = CGPath(roundedRect: rect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        canvas.addPath(border)
        canvas.clip()
        canvas.draw(page, in: rect)
        return canvas.makeImage()
    }

    func copyFullPageImage(to clipboard: NSPasteboard = .general, save: Bool = false, markup: Bool = false) {
        guard !isCapturingPage, let tab = currentTab, let url = tab.url else { return }
        guard let webView = currentController?.page.view as? WKWebView, webView.window != nil else {
            showToast("Couldn’t capture this page")
            return
        }
        let profile = library.browsingProfile(for: tab)

        isCapturingPage = true
        Task {
            defer { isCapturingPage = false }
            let pdf = try? await webView.pdf(configuration: WKPDFConfiguration())
            guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
            guard let pdf else {
                showToast("Couldn’t capture this page")
                return
            }
            let backingScale = webView.window?.backingScaleFactor ?? 1
            let png = await PageCaptureImage.png(from: pdf, backingScale: backingScale)
            guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
            guard let png else {
                showToast("Couldn’t capture this page")
                return
            }

            await finishCapture(png, markup: markup, save: save, window: webView.window, isPrivate: tab.isPrivate, to: clipboard, confirmation: "Full page image copied")
        }
    }

    @discardableResult
    func selectPageArea(to clipboard: NSPasteboard = .general, save: Bool = false, markup: Bool = false) -> RegionCaptureView? {
        selectPageCapture(.area, to: clipboard, save: save, markup: markup)
    }

    @discardableResult
    func selectPageElement(to clipboard: NSPasteboard = .general, save: Bool = false) -> RegionCaptureView? {
        selectPageCapture(.element, to: clipboard, save: save)
    }

    private func selectPageCapture(_ mode: RegionCaptureView.Mode, to clipboard: NSPasteboard, save: Bool, markup: Bool = false) -> RegionCaptureView? {
        guard !isCapturingPage, let tab = currentTab, let url = tab.url else { return nil }
        guard let webView = currentController?.page.view as? WKWebView,
              webView.window != nil, webView.superview != nil else {
            showToast("Couldn’t capture this page")
            return nil
        }
        let profile = library.browsingProfile(for: tab)
        let picker = RegionCaptureView.present(on: webView, mode: mode) { [weak self, weak webView] selection in
            guard let self, let webView, !isCapturingPage, currentTab === tab, tab.url == url,
                  library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
            isCapturingPage = true
            Task {
                defer { isCapturingPage = false }
                let rect: CGRect?
                switch selection {
                case .area(let area): rect = area
                case .element(let point, _): rect = await PageCaptureImage.element(at: point, in: webView)
                case .shape: rect = nil
                }
                guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
                let failure = mode == .area ? "Couldn’t capture this area" : "Couldn’t capture this element"
                guard let rect else {
                    showToast(failure)
                    return
                }
                let configuration = WKSnapshotConfiguration()
                configuration.rect = rect
                let backing = webView.window?.backingScaleFactor ?? 1
                if let width = PageCaptureImage.snapshotWidth(for: rect, backingScale: backing) {
                    configuration.snapshotWidth = NSNumber(value: width)
                }
                let snapshot = try? await webView.takeSnapshot(configuration: configuration)
                let image = snapshot?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                let png: Data?
                if let image {
                    png = await PageCaptureImage.png(from: image)
                } else {
                    png = nil
                }
                guard currentTab === tab, tab.url == url, library.browsingProfile(for: tab) == profile, library.existingController(for: tab)?.page?.view === webView else { return }
                guard let png else {
                    showToast(failure)
                    return
                }
                let confirmation = mode == .area ? "Page area copied" : "Page element copied"
                await finishCapture(png, markup: markup, save: save, window: webView.window, isPrivate: tab.isPrivate, to: clipboard, confirmation: confirmation)
            }
        }
        if picker != nil {
            showToast(mode == .area ? "Drag to select an area · Esc to cancel" : "Click an element · Esc to cancel")
        }
        return picker
    }

    private func finishCapture(_ png: Data, markup: Bool, save: Bool, window: NSWindow?, isPrivate: Bool, to clipboard: NSPasteboard, confirmation: String) async {
        if markup {
            guard let image = NSBitmapImageRep(data: png)?.cgImage else {
                showToast("Couldn’t open the capture editor")
                return
            }
            CaptureEditors.shared.open(image, scale: window?.backingScaleFactor ?? 1,
                                       sourceURL: isPrivate ? nil : currentTab?.url, library: library, browser: self)
            return
        }
        guard save else {
            guard copyCapture(png, isPrivate: isPrivate, to: clipboard) else {
                showToast("Couldn’t copy the page image")
                return
            }
            do {
                if let file = try await PageCaptureImage.saveCopyIfEnabled(png, in: engine.downloadsDirectory, isPrivate: isPrivate) {
                    recordPageCapture(file)
                    showToast("Image copied and saved to Downloads")
                } else { showToast(confirmation) }
            } catch { showToast("Image copied. Couldn’t save the Downloads copy.") }
            return
        }
        guard let window else { showToast("Couldn’t save the page image"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Page Capture.png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.writePageCapture(png, to: url, isPrivate: isPrivate)
                self.showToast("Page image saved")
            } catch {
                self.showToast("Couldn’t save the page image")
            }
        }
    }

    func writePageCapture(_ png: Data, to url: URL, isPrivate: Bool) throws {
        try png.write(to: url, options: .atomic)
        guard !isPrivate else { return }
        recordPageCapture(url)
    }

    private func recordPageCapture(_ url: URL) {
        let item = EngineDownload(filename: url.lastPathComponent, sourceURL: nil)
        item.fileURL = url
        item.progress = 1
        item.status = .finished
        library.downloads.insert(item, at: 0)
    }

    private func copyCapture(_ png: Data, isPrivate: Bool, to clipboard: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if isPrivate {
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        }
        clipboard.prepareForNewContents(with: .currentHostOnly)
        return clipboard.writeObjects([item])
    }
}

extension Library {
    func saveScreenshot(_ data: Data, fileExtension: String, sourceURL: URL?, in browser: Browser?) -> Bool {
        let folder = engine.downloadsDirectory
        let name = CaptureGeometry.filename(at: Date(), fileExtension: fileExtension) {
            FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
        }
        let file = folder.appending(path: name)
        do {
            try data.write(to: file, options: .withoutOverwriting)
        } catch {
            browser?.showToast("Couldn’t save the capture")
            return false
        }
        if let sourceURL {
            let item = EngineDownload(filename: name, sourceURL: sourceURL)
            item.fileURL = file
            item.progress = 1
            item.status = .finished
            downloads.insert(item, at: 0)
        }
        return true
    }
}
