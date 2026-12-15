import SwiftUI
#if os(macOS)
import AppKit
#endif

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
            #if os(macOS)
            Button("Share as File…", systemImage: "doc") { CollectionFileShare.show(archive) }
            #else
            ShareLink(item: archive, preview: SharePreview(archive.name)) {
                Label("Share as File…", systemImage: "doc")
            }
            #endif
        }
    }
}

#if os(macOS)
/// macOS discovers file services from an actual file URL. A JSON data provider alone
/// can leave only Copy in the picker. Create the file only after an explicit click.
@MainActor
public final class CollectionFileShare: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private static var active: Set<CollectionFileShare> = []
    private let file: URL
    private let picker: NSSharingServicePicker

    private init(file: URL) {
        self.file = file
        picker = NSSharingServicePicker(items: [file])
        super.init()
        picker.delegate = self
    }

    public static func show(_ archive: SpaceLinkArchive) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
        do {
            let share = CollectionFileShare(file: try archive.temporaryShareFile())
            // Both the picker and individual services hold their delegates weakly.
            active.insert(share)
            let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let anchor = view.bounds.contains(point) ? point : CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            share.picker.show(relativeTo: NSRect(origin: anchor, size: .init(width: 1, height: 1)), of: view, preferredEdge: .minY)
        } catch {
            NSApp.presentError(error)
        }
    }

    public nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
        self
    }

    public nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { Task { @MainActor in self.finish() } }
    }

    public func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { finish() }
    public func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) { finish() }

    private func finish() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        Self.active.remove(self)
    }
}

extension SpaceLinkArchive {
    func temporaryShareFile() throws -> URL {
        let data = try encoded()
        let directory = FileManager.default.temporaryDirectory.appending(path: "Ark-Share-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let file = directory.appending(component: collectionFileName)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
#endif
