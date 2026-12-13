import AppKit
import SwiftUI
import Observation
import BrowserCore
import UniformTypeIdentifiers
import ImageIO

/// Ark's local freeform boards. Data and captures stay on this Mac for now.
struct EaselCard: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case page, note, image, drawing }
    let id: UUID
    var kind: Kind
    var x: Double
    var y: Double
    var title: String
    var text: String
    var url: URL?
    var imageName: String?
    var strokes: [[EaselPoint]]?
    var width: Double?
    var height: Double?
    var noteColor: String?

    enum NoteColor: String, CaseIterable, Identifiable {
        case yellow, pink, blue, green
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var tint: Color {
            switch self { case .yellow: .yellow; case .pink: .pink; case .blue: .blue; case .green: .green }
        }
        var html: String {
            switch self { case .yellow: "#fff8cc"; case .pink: "#ffe3ee"; case .blue: "#e1edff"; case .green: "#e4f5e2" }
        }
    }
    var resolvedNoteColor: NoteColor { noteColor.flatMap(NoteColor.init(rawValue:)) ?? .yellow }

    var cardWidth: Double {
        let standard = kind == .image || kind == .drawing ? 320.0 : 260.0
        guard let width, width.isFinite else { return standard }
        return min(1000, max(180, width))
    }
    var cardHeight: Double {
        let standard = kind == .image || kind == .drawing ? 230.0 : 190.0
        guard let height, height.isFinite else { return standard }
        return min(800, max(140, height))
    }

    init(id: UUID = UUID(), kind: Kind, x: Double, y: Double, title: String, text: String = "", url: URL? = nil,
         imageName: String? = nil, strokes: [[EaselPoint]]? = nil) {
        self.id = id; self.kind = kind; self.x = x; self.y = y
        self.title = title; self.text = text; self.url = url; self.imageName = imageName; self.strokes = strokes
    }
}

struct EaselPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
}

struct EaselBoard: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var cards: [EaselCard]
    init(id: UUID = UUID(), name: String, cards: [EaselCard] = []) {
        self.id = id; self.name = name; self.cards = cards
    }
}

@MainActor @Observable
final class EaselStore {
    private static let selectedBoardKey = "ark.easels.selectedBoardID"
    private(set) var boards: [EaselBoard]
    private(set) var hasUnsavedChanges = false
    private let fileURL: URL
    private let imageDirectory: URL

    var preferredBoard: EaselBoard? {
        guard let id = UserDefaults.standard.string(forKey: Self.selectedBoardKey).flatMap(UUID.init(uuidString:)) else { return firstBoard }
        return boards.first(where: { $0.id == id }) ?? firstBoard
    }

    func rememberSelection(_ id: UUID) {
        guard boards.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id.uuidString, forKey: Self.selectedBoardKey)
    }

    init(fileURL: URL) {
        self.fileURL = fileURL
        imageDirectory = fileURL.deletingLastPathComponent().appending(path: "EaselImages", directoryHint: .isDirectory)
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([EaselBoard].self, from: data), !saved.isEmpty {
            boards = saved
        } else {
            boards = [EaselBoard(name: "Ideas")]
        }
    }

    var firstBoard: EaselBoard? { boards.first }

    private func placement(after count: Int) -> (Double, Double) {
        // Keep a newly inserted card within the same board bounds the drag path enforces.
        // Without this, a long-lived board could create cards below its visible/exportable area
        // and the first move would appear to jump them upward when clamped.
        (190 + Double(count % 4) * 340, min(1650, 150 + Double(count / 4) * 240))
    }

    @discardableResult func addBoard() -> EaselBoard? {
        let board = EaselBoard(name: "New Easel")
        let updated = boards + [board]
        guard persist(updated) else { return nil }
        boards = updated
        return board
    }

    @discardableResult func renameBoard(_ id: UUID, to name: String) -> Bool {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        var updated = boards
        updated[i].name = String(name.prefix(80))
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    /// Persist the new board list before removing any now-unreferenced image assets.
    @discardableResult func deleteBoard(_ id: UUID) -> UUID? {
        guard let index = boards.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = boards[index]
        var remaining = boards
        remaining.remove(at: index)
        if remaining.isEmpty { remaining = [EaselBoard(name: "Ideas")] }
        guard persist(remaining) else { return nil }
        boards = remaining
        let stillUsed = Set(remaining.flatMap { $0.cards.compactMap(\.imageName) })
        for name in Set(removed.cards.compactMap(\.imageName)).subtracting(stillUsed) {
            if let url = imageURL(named: name) { try? FileManager.default.removeItem(at: url) }
        }
        return remaining[min(index, remaining.count - 1)].id
    }

    @discardableResult func addPage(_ url: URL, title: String, to boardID: UUID) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil, url.user == nil, url.password == nil,
              let i = boards.firstIndex(where: { $0.id == boardID }) else { return false }
        let (x, y) = placement(after: boards[i].cards.count)
        var updated = boards
        updated[i].cards.append(EaselCard(kind: .page, x: x, y: y,
                                         title: title.isEmpty ? (url.host() ?? url.absoluteString) : title, url: url))
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    @discardableResult func addNote(to boardID: UUID) -> UUID? {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return nil }
        let (x, y) = placement(after: boards[i].cards.count)
        let card = EaselCard(kind: .note, x: x, y: y, title: "Note")
        var updated = boards
        updated[i].cards.append(card)
        guard persist(updated) else { return nil }
        boards = updated
        return card.id
    }

    @discardableResult func addDrawing(to boardID: UUID) -> UUID? {
        guard let i = boards.firstIndex(where: { $0.id == boardID }) else { return nil }
        let (x, y) = placement(after: boards[i].cards.count)
        let card = EaselCard(kind: .drawing, x: x, y: y, title: "Doodle", strokes: [])
        var updated = boards
        updated[i].cards.append(card)
        guard persist(updated) else { return nil }
        boards = updated
        return card.id
    }

    @discardableResult func addClipboardImage(to boardID: UUID, pasteboard: NSPasteboard = .general) -> Bool {
        guard let data = pasteboard.data(forType: .png) else { return false }
        return addImage(data, title: "Capture", to: boardID)
    }

    @discardableResult func addImageFile(_ url: URL, to boardID: UUID) async -> Bool {
        guard boards.contains(where: { $0.id == boardID }) else { return false }
        let png = await Task.detached(priority: .userInitiated) { Self.readImageFile(url) }.value
        guard let png, !Task.isCancelled else { return false }
        let name = url.deletingPathExtension().lastPathComponent
        return addImage(png, title: name.isEmpty ? "Image" : String(name.prefix(80)), to: boardID)
    }

    private nonisolated static func readImageFile(_ url: URL) -> Data? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              size.isRegularFile == true, let bytes = size.fileSize, bytes > 0, bytes <= 15 * 1_024 * 1_024,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0,
              bitmap.pixelsWide <= 10_000, bitmap.pixelsHigh <= 10_000,
              bitmap.pixelsWide * bitmap.pixelsHigh <= 40_000_000 else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    @discardableResult func addImage(_ data: Data, title: String, to boardID: UUID) -> Bool {
        guard data.count <= 15 * 1_024 * 1_024, NSImage(data: data) != nil,
              let i = boards.firstIndex(where: { $0.id == boardID }) else { return false }
        do {
            try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
            let name = "\(UUID().uuidString).png"
            let image = imageDirectory.appending(path: name)
            try data.write(to: image, options: .atomic)
            let (x, y) = placement(after: boards[i].cards.count)
            var updated = boards
            updated[i].cards.append(EaselCard(kind: .image, x: x, y: y, title: title, imageName: name))
            guard persist(updated) else { try? FileManager.default.removeItem(at: image); return false }
            boards = updated
            return true
        } catch { return false }
    }

    /// Rotates a copy of the asset, preserving other cards that reference the original.
    @discardableResult func rotateImage(_ cardID: UUID, in boardID: UUID) async -> Bool {
        guard let board = boards.first(where: { $0.id == boardID }),
              let card = board.cards.first(where: { $0.id == cardID && $0.kind == .image }),
              let oldName = card.imageName, let original = imageURL(named: oldName) else { return false }
        let strokes = card.strokes
        guard let data = await Task.detached(priority: .userInitiated, operation: { Self.rotatedImage(at: original) }).value,
              !Task.isCancelled,
              let boardIndex = boards.firstIndex(where: { $0.id == boardID }),
              let cardIndex = boards[boardIndex].cards.firstIndex(where: { $0.id == cardID && $0.imageName == oldName && $0.strokes == strokes }) else { return false }
        do {
            try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
            let newName = "\(UUID().uuidString).png"
            let newFile = imageDirectory.appending(path: newName)
            try data.write(to: newFile, options: .atomic)
            var updated = boards
            updated[boardIndex].cards[cardIndex].imageName = newName
            updated[boardIndex].cards[cardIndex].strokes = strokes?.map { stroke in
                stroke.map { EaselPoint(x: 1 - $0.y, y: $0.x) }
            }
            guard persist(updated) else { try? FileManager.default.removeItem(at: newFile); return false }
            boards = updated
            if !boards.contains(where: { $0.cards.contains(where: { $0.imageName == oldName }) }) {
                try? FileManager.default.removeItem(at: original)
            }
            return true
        } catch { return false }
    }

    private nonisolated static func rotatedImage(at url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 0, image.height > 0, image.width <= 10_000, image.height <= 10_000,
              image.width * image.height <= 40_000_000,
              let context = CGContext(data: nil, width: image.height, height: image.width, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(image.width))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let rotated = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, rotated, nil)
        guard CGImageDestinationFinalize(destination), output.length <= 15 * 1_024 * 1_024 else { return nil }
        return output as Data
    }

    func updateText(_ text: String, for cardID: UUID, in boardID: UUID) {
        update(cardID, in: boardID) { $0.text = text }
    }

    func updateStrokes(_ strokes: [[EaselPoint]], for cardID: UUID, in boardID: UUID) {
        update(cardID, in: boardID) { $0.strokes = strokes }
    }

    func move(_ cardID: UUID, in boardID: UUID, by delta: CGSize) {
        update(cardID, in: boardID) {
            $0.x = min(2400 - $0.cardWidth / 2, max($0.cardWidth / 2, $0.x + delta.width))
            $0.y = min(1800 - $0.cardHeight / 2, max($0.cardHeight / 2, $0.y + delta.height))
        }
    }

    func resize(_ cardID: UUID, in boardID: UUID, by delta: CGSize) {
        guard delta.width.isFinite, delta.height.isFinite else { return }
        update(cardID, in: boardID) {
            $0.width = min(1000, max(180, $0.cardWidth + delta.width))
            $0.height = min(800, max(140, $0.cardHeight + delta.height))
            $0.x = min(2400 - $0.cardWidth / 2, max($0.cardWidth / 2, $0.x))
            $0.y = min(1800 - $0.cardHeight / 2, max($0.cardHeight / 2, $0.y))
        }
    }

    @discardableResult func duplicate(_ cardID: UUID, in boardID: UUID) -> Bool {
        guard let index = boards.firstIndex(where: { $0.id == boardID }),
              let original = boards[index].cards.first(where: { $0.id == cardID }) else { return false }
        var copy = EaselCard(kind: original.kind,
                             x: min(2400 - original.cardWidth / 2, original.x + 30),
                             y: min(1800 - original.cardHeight / 2, original.y + 30),
                             title: original.title, text: original.text, url: original.url,
                             imageName: original.imageName, strokes: original.strokes)
        copy.width = original.width
        copy.height = original.height
        copy.noteColor = original.noteColor
        var updated = boards
        updated[index].cards.append(copy)
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    @discardableResult func renameCard(_ cardID: UUID, in boardID: UUID, to title: String) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let board = boards.firstIndex(where: { $0.id == boardID }),
              let index = boards[board].cards.firstIndex(where: { $0.id == cardID }) else { return false }
        var updated = boards
        updated[board].cards[index].title = String(clean.prefix(80))
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    @discardableResult func setNoteColor(_ color: EaselCard.NoteColor, for cardID: UUID, in boardID: UUID) -> Bool {
        guard let board = boards.firstIndex(where: { $0.id == boardID }),
              let index = boards[board].cards.firstIndex(where: { $0.id == cardID && $0.kind == .note }) else { return false }
        var updated = boards
        updated[board].cards[index].noteColor = color.rawValue
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    @discardableResult func setFront(_ front: Bool, for cardID: UUID, in boardID: UUID) -> Bool {
        guard let board = boards.firstIndex(where: { $0.id == boardID }),
              let index = boards[board].cards.firstIndex(where: { $0.id == cardID }) else { return false }
        var updated = boards
        let card = updated[board].cards.remove(at: index)
        if front { updated[board].cards.append(card) } else { updated[board].cards.insert(card, at: 0) }
        guard persist(updated) else { return false }
        boards = updated
        return true
    }

    @discardableResult func remove(_ cardID: UUID, from boardID: UUID) -> Bool {
        guard let b = boards.firstIndex(where: { $0.id == boardID }),
              let c = boards[b].cards.firstIndex(where: { $0.id == cardID }) else { return false }
        var updated = boards
        let card = updated[b].cards.remove(at: c)
        guard persist(updated) else { return false }
        boards = updated
        if let name = card.imageName,
           !boards.contains(where: { $0.cards.contains(where: { $0.imageName == name }) }),
           let url = imageURL(named: name) {
            try? FileManager.default.removeItem(at: url)
        }
        return true
    }

    func imageURL(named name: String?) -> URL? {
        guard let name else { return nil }
        let url = imageDirectory.appending(path: name).standardizedFileURL
        return url.deletingLastPathComponent() == imageDirectory.standardizedFileURL ? url : nil
    }

    @discardableResult func exportPNG(_ boardID: UUID, to url: URL) -> Bool {
        guard let png = pngData(for: boardID) else { return false }
        do {
            try png.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    func sharePNGURL(for boardID: UUID) -> URL? {
        guard let board = boards.first(where: { $0.id == boardID }),
              let png = pngData(for: boardID) else { return nil }
        let filename = board.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let exportName = filename.isEmpty ? "Export" : filename
        let url = FileManager.default.temporaryDirectory
            .appending(path: "Ark Easel \(exportName)-\(UUID().uuidString).png")
        do {
            try png.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }

    func exportAllAsZip(to outputURL: URL) async -> Bool {
        let pages = boards.enumerated().map { index, board in
            EaselArchivePage(fileName: "easel-\(index + 1).html", html: Self.archiveHTML(board, imageURL: { self.imageURL(named: $0) }))
        }
        let assets = boards.flatMap(\.cards).compactMap { card -> EaselArchiveAsset? in
            guard card.kind == .image, let source = imageURL(named: card.imageName) else { return nil }
            return EaselArchiveAsset(source: source, name: "\(card.id.uuidString).png")
        }
        let names = boards.map(\.name)
        return await Task.detached(priority: .userInitiated) {
            EaselArchiveExporter.createZip(pages: pages, assets: assets, boardNames: names, to: outputURL)
        }.value
    }

    private static func archiveHTML(_ board: EaselBoard, imageURL: (String?) -> URL?) -> String {
        let contents = board.cards.map { card -> String in
            let width = card.cardWidth
            let height = card.cardHeight
            let inner: String
            switch card.kind {
            case .page:
                if let url = card.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    inner = "<a href=\"\(escapeHTML(url.absoluteString))\">\(escapeHTML(card.title))</a><p>\(escapeHTML(url.absoluteString))</p>"
                } else { inner = "<p>\(escapeHTML(card.title))</p>" }
            case .note:
                inner = "<p class=\"note\">\(escapeHTML(card.text))</p>"
            case .image:
                let imageSize = imageURL(card.imageName).flatMap { NSImage(contentsOf: $0)?.size }
                let imageWidth = imageSize.map { Double($0.width) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
                let imageHeight = imageSize.map { Double($0.height) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1
                let paths = (card.strokes ?? []).compactMap { stroke -> String? in
                    guard !stroke.isEmpty else { return nil }
                    let points = stroke.enumerated().map { index, point in
                        "\(index == 0 ? "M" : "L")\(String(format: "%.4f", point.x * imageWidth)) \(String(format: "%.4f", point.y * imageHeight))"
                    }.joined(separator: " ")
                    let dot = stroke.count == 1 ? " L\(String(format: "%.4f", stroke[0].x * imageWidth)) \(String(format: "%.4f", stroke[0].y * imageHeight))" : ""
                    return "<path d=\"\(points)\(dot)\"/>"
                }.joined()
                inner = imageURL(card.imageName).map { _ in
                    "<div class=\"image-wrap\"><svg viewBox=\"0 0 \(imageWidth) \(imageHeight)\" aria-label=\"\(escapeHTML(card.title))\"><image href=\"assets/\(card.id.uuidString).png\" width=\"\(imageWidth)\" height=\"\(imageHeight)\"/>\(paths)</svg></div>"
                } ?? "<p>Image unavailable</p>"
            case .drawing:
                let paths = (card.strokes ?? []).compactMap { stroke -> String? in
                    guard let first = stroke.first else { return nil }
                    if stroke.count == 1 {
                        return "<circle cx=\"\(first.x)\" cy=\"\(first.y)\" r=\"1.5\" fill=\"#222\" stroke=\"none\"/>"
                    }
                    let points = stroke.enumerated().map { index, point in
                        "\(index == 0 ? "M" : "L")\(String(format: "%.1f", point.x)) \(String(format: "%.1f", point.y))"
                    }.joined(separator: " ")
                    return "<path d=\"\(points)\"/>"
                }.joined()
                inner = "<svg viewBox=\"0 0 \(width - 24) \(height - 76)\" aria-label=\"Doodle\">\(paths)</svg>"
            }
            let color = card.kind == .note ? ";background:\(card.resolvedNoteColor.html)" : ""
            return "<article style=\"left:\(card.x - Double(width) / 2)px;top:\(card.y - Double(height) / 2)px;width:\(width)px;height:\(height)px\(color)\"><h2>\(escapeHTML(card.title))</h2>\(inner)</article>"
        }.joined(separator: "\n")
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(escapeHTML(board.name))</title><style>
        *{box-sizing:border-box}body{margin:0;width:2400px;height:1800px;position:relative;background:#f4f4f4;color:#222;font:14px -apple-system,BlinkMacSystemFont,sans-serif;background-image:radial-gradient(#bbb 1px,transparent 1px);background-size:28px 28px}article{position:absolute;padding:12px;border:1px solid #ddd;border-radius:12px;background:white;box-shadow:0 4px 18px #0002;overflow:hidden}h2{font-size:12px;margin:0 0 8px}p{line-height:1.5;overflow-wrap:anywhere}a{color:#1565c0}svg{width:100%;height:calc(100% - 28px);fill:none;stroke:#222;stroke-width:3;stroke-linecap:round;stroke-linejoin:round}.image-wrap{width:100%;height:calc(100% - 24px)}.image-wrap svg{width:100%;height:100%;stroke:#e12e42}.image-wrap path{vector-effect:non-scaling-stroke}.note{white-space:pre-wrap}
        </style></head><body>\(contents)</body></html>
        """
    }

    nonisolated fileprivate static func escapeHTML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func pngData(for boardID: UUID) -> Data? {
        guard let board = boards.first(where: { $0.id == boardID }) else { return nil }
        let renderer = ImageRenderer(content: EaselExportCanvas(board: board, store: self))
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    private func update(_ cardID: UUID, in boardID: UUID, _ change: (inout EaselCard) -> Void) {
        guard let b = boards.firstIndex(where: { $0.id == boardID }),
              let c = boards[b].cards.firstIndex(where: { $0.id == cardID }) else { return }
        change(&boards[b].cards[c]); save()
    }

    @discardableResult func save() -> Bool {
        let saved = persist(boards)
        hasUnsavedChanges = !saved
        return saved
    }

    private func persist(_ boards: [EaselBoard]) -> Bool {
        guard let data = try? JSONEncoder().encode(boards) else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            hasUnsavedChanges = false
            return true
        } catch { return false }
    }
}

private struct EaselArchivePage: Sendable { let fileName: String; let html: String }
private struct EaselArchiveAsset: Sendable { let source: URL; let name: String }

private enum EaselArchiveExporter {
    static func createZip(pages: [EaselArchivePage], assets: [EaselArchiveAsset], boardNames: [String], to outputURL: URL) -> Bool {
        let work = FileManager.default.temporaryDirectory.appending(path: "Ark-Easels-\(UUID().uuidString)", directoryHint: .isDirectory)
        let root = work.appending(path: "Ark Easels", directoryHint: .isDirectory)
        let assetDirectory = root.appending(path: "assets", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: work) }
        do {
            try FileManager.default.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
            let links = zip(boardNames.indices, pages).map { index, page in
                "<li><a href=\"\(page.fileName)\">\(EaselStore.escapeHTML(boardNames[index]))</a></li>"
            }.joined(separator: "\n")
            let index = "<!doctype html><html><meta charset=\"utf-8\"><title>Ark Easels</title><h1>Ark Easels</h1><ul>\(links)</ul></html>"
            try Data(index.utf8).write(to: root.appending(path: "index.html"), options: .atomic)
            for page in pages { try Data(page.html.utf8).write(to: root.appending(path: page.fileName), options: .atomic) }
            for asset in assets { try FileManager.default.copyItem(at: asset.source, to: assetDirectory.appending(path: asset.name)) }
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", root.path, outputURL.path]
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch { return false }
    }
}

struct EaselView: View {
    @Environment(Browser.self) private var browser
    @Bindable var store: EaselStore
    @State private var boardID: UUID
    @State private var renaming = false
    @State private var renamingBoardID: UUID?
    @State private var confirmingDelete = false
    @State private var deletingBoardID: UUID?
    @State private var nameDraft = ""

    init(store: EaselStore) {
        self.store = store
        _boardID = State(initialValue: store.preferredBoard?.id ?? UUID())
    }

    private var board: EaselBoard? { store.boards.first(where: { $0.id == boardID }) ?? store.firstBoard }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if store.hasUnsavedChanges {
                HStack {
                    Label("Easel changes couldn’t be saved. Keep Ark open and try again.", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Retry Save") { _ = store.save() }
                }
                .padding(10)
                .background(.yellow.opacity(0.2))
            }
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            if let board {
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        EaselGrid()
                        ForEach(board.cards) { card in
                            EaselCardView(card: card, boardID: board.id, store: store) { url in browser.newTab(url: url) }
                                .position(x: card.x, y: card.y)
                        }
                    }.frame(width: 2400, height: 1800, alignment: .topLeading)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
                .overlay { if board.cards.isEmpty { emptyState } }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            if let preferred = store.preferredBoard { boardID = preferred.id }
        }
        .onChange(of: boardID) { _, id in store.rememberSelection(id) }
        .onChange(of: store.boards.map(\.id)) { _, ids in
            if !ids.contains(boardID), let first = ids.first { boardID = first }
        }
        .alert("Rename Easel", isPresented: $renaming) {
            TextField("Name", text: $nameDraft)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                if let id = renamingBoardID, !store.renameBoard(id, to: nameDraft) {
                    browser.showToast("Couldn’t rename the Easel")
                }
            }
        }
        .confirmationDialog("Delete this Easel?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Easel", role: .destructive) {
                guard let id = deletingBoardID else { return }
                if let next = store.deleteBoard(id) { boardID = next }
                else { browser.showToast("Couldn’t delete the Easel") }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes the Easel and its cards from this Mac.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button { browser.openLibrary() } label: { Label("Library", systemImage: "chevron.left") }.buttonStyle(.plain)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 22)
            Menu {
                ForEach(store.boards) { item in Button(item.name) { boardID = item.id } }
                Divider()
                Button("New Easel", systemImage: "plus") {
                    if let board = store.addBoard() { boardID = board.id }
                    else { browser.showToast("Couldn’t create the Easel") }
                }
                Button("Rename Easel…", systemImage: "pencil") {
                    renamingBoardID = board?.id
                    nameDraft = board?.name ?? ""
                    renaming = renamingBoardID != nil
                }
                Button("Delete Easel…", systemImage: "trash", role: .destructive) {
                    deletingBoardID = board?.id
                    confirmingDelete = deletingBoardID != nil
                }
                    .disabled(board == nil)
            } label: {
                Label(board?.name ?? "Easel", systemImage: "rectangle.on.rectangle.angled").font(.system(size: 14, weight: .semibold))
            }.menuStyle(.button).buttonStyle(.plain)
            Spacer()
            Button { shareBoard() } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .disabled(board == nil)
            Button { exportBoard() } label: { Label("Export PNG…", systemImage: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .disabled(board == nil)
            Button { exportAllBoards() } label: { Label("Export All…", systemImage: "archivebox") }
                .buttonStyle(.plain)
                .disabled(store.boards.isEmpty)
            Menu {
                Button("Add Note", systemImage: "note.text") {
                    if store.addNote(to: boardID) == nil { browser.showToast("Couldn’t add the note") }
                }
                Button("Add Doodle", systemImage: "scribble") {
                    if store.addDrawing(to: boardID) == nil { browser.showToast("Couldn’t add the doodle") }
                }
                Button("Add Clipboard Image", systemImage: "photo") {
                    if !store.addClipboardImage(to: boardID) { browser.showToast("Couldn’t add the clipboard image") }
                }
                    .disabled(NSPasteboard.general.data(forType: .png) == nil)
                Button("Add Image File…", systemImage: "photo.badge.plus") { addImageFile() }
            } label: { Label("Add to Easel", systemImage: "plus") }.buttonStyle(.borderedProminent)
        }.padding(.horizontal, 22).padding(.vertical, 12)
    }

    private func addImageFile() {
        guard let window = browser.nsWindow, window.attachedSheet == nil else { return }
        let targetBoard = boardID
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                if !(await store.addImageFile(url, to: targetBoard)) {
                    browser.showToast("Couldn’t add that image")
                }
            }
        }
    }

    private func exportBoard() {
        guard let board, let window = browser.nsWindow, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = board.name + ".png"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            browser.showToast(store.exportPNG(board.id, to: url) ? "Easel exported" : "Couldn’t export Easel")
        }
    }

    private func shareBoard() {
        guard let board, let window = browser.nsWindow,
              let url = store.sharePNGURL(for: board.id) else {
            browser.showToast("Couldn’t prepare Easel to share")
            return
        }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: .zero, of: window.contentView ?? NSView(), preferredEdge: .minY)
    }

    private func exportAllBoards() {
        guard let window = browser.nsWindow, window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "zip") ?? .archive]
        panel.nameFieldStringValue = "Ark Easels.zip"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                browser.showToast(await store.exportAllAsZip(to: url) ? "Easels exported" : "Couldn’t export Easels")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(.secondary)
            Text("A space for your ideas").font(.system(size: 19, weight: .semibold))
            Text("Add a note, doodle, or image. On a web page, use its context menu to add a link or capture to an Easel.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 390)
        }.padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).allowsHitTesting(false)
    }
}

/// Static, interaction-free rendering used for a lossless single-board PNG export.
private struct EaselExportCanvas: View {
    let board: EaselBoard
    let store: EaselStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: .underPageBackgroundColor)
            EaselGrid()
            ForEach(board.cards) { card in
                EaselExportCard(card: card, imageURL: store.imageURL(named: card.imageName))
                    .position(x: card.x, y: card.y)
            }
        }
        .frame(width: 2400, height: 1800)
        .clipped()
    }
}

private struct EaselExportCard: View {
    let card: EaselCard
    let imageURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            switch card.kind {
            case .page:
                Text(card.url?.absoluteString ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            case .note:
                Text(card.text).font(.system(size: 13)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .image:
                if let imageURL, let image = NSImage(contentsOf: imageURL) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .overlay { EaselImageStrokes(strokes: card.strokes ?? []).allowsHitTesting(false) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .drawing:
                EaselDoodle(strokes: card.strokes ?? [])
            }
        }
        .padding(12)
        .frame(width: card.cardWidth, height: card.cardHeight)
        .background(card.kind == .note ? card.resolvedNoteColor.tint.opacity(0.2) : Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }
}

private struct EaselDoodle: View {
    let strokes: [[EaselPoint]]

    var body: some View {
        Canvas { context, _ in
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                if stroke.count == 1 {
                    let dot = CGRect(x: first.x - 1.5, y: first.y - 1.5, width: 3, height: 3)
                    context.fill(Path(ellipseIn: dot), with: .color(.primary))
                    continue
                }
                var path = Path()
                path.move(to: CGPoint(x: first.x, y: first.y))
                for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
                context.stroke(path, with: .color(.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct EaselGrid: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for x in stride(from: 0.0, through: size.width, by: 28) {
                for y in stride(from: 0.0, through: size.height, by: 28) {
                    path.addEllipse(in: CGRect(x: x, y: y, width: 1.3, height: 1.3))
                }
            }
            context.fill(path, with: .color(.primary.opacity(0.09)))
        }.allowsHitTesting(false)
    }
}

/// Image annotation coordinates are normalized so they follow the card in exports.
private struct EaselImageStrokes: View {
    let strokes: [[EaselPoint]]
    var body: some View {
        Canvas { context, size in
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                var path = Path()
                path.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
                if stroke.count == 1 { path.addLine(to: CGPoint(x: first.x * size.width, y: first.y * size.height)) }
                for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
                context.stroke(path, with: .color(.red), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct EaselCardView: View {
    @Environment(Browser.self) private var browser
    let card: EaselCard
    let boardID: UUID
    let store: EaselStore
    let open: (URL) -> Void
    @State private var noteText: String
    @State private var strokes: [[EaselPoint]]
    @State private var draftStroke: [EaselPoint] = []
    @State private var annotating = false
    @State private var renaming = false
    @State private var newTitle = ""
    @GestureState private var resizeDelta: CGSize = .zero

    init(card: EaselCard, boardID: UUID, store: EaselStore, open: @escaping (URL) -> Void) {
        self.card = card; self.boardID = boardID; self.store = store; self.open = open
        _noteText = State(initialValue: card.text)
        _strokes = State(initialValue: card.strokes ?? [])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(card.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .focusable()
                    .accessibilityLabel("\(card.title), X \(card.x, format: .number.precision(.fractionLength(0))), Y \(card.y, format: .number.precision(.fractionLength(0)))")
                    .accessibilityHint("Use the arrow keys to move this card.")
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: moveCard(x: -20)
                        case .right: moveCard(x: 20)
                        case .up: moveCard(y: -20)
                        case .down: moveCard(y: 20)
                        default: break
                        }
                    }
                    .accessibilityAction(named: "Move Left") { moveCard(x: -20) }
                    .accessibilityAction(named: "Move Right") { moveCard(x: 20) }
                    .accessibilityAction(named: "Move Up") { moveCard(y: -20) }
                    .accessibilityAction(named: "Move Down") { moveCard(y: 20) }
                Spacer(minLength: 0)
                if card.kind == .image {
                    Button { annotating.toggle() } label: {
                        Image(systemName: annotating ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    }.buttonStyle(.plain)
                        .accessibilityLabel(annotating ? "Finish annotating" : "Annotate image")
                        .chromeHint(annotating ? "Finish annotating" : "Annotate image")
                    if !strokes.isEmpty {
                        Button {
                            strokes.removeLast()
                            store.updateStrokes(strokes, for: card.id, in: boardID)
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }.buttonStyle(.plain).accessibilityLabel("Undo last annotation").chromeHint("Undo last annotation")
                        Button { strokes = []; store.updateStrokes([], for: card.id, in: boardID) } label: {
                            Image(systemName: "trash")
                        }.buttonStyle(.plain).accessibilityLabel("Clear annotations").chromeHint("Clear annotations")
                    }
                }
                if card.kind == .drawing, !strokes.isEmpty {
                    Button {
                        strokes.removeLast()
                        store.updateStrokes(strokes, for: card.id, in: boardID)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }.buttonStyle(.plain).accessibilityLabel("Undo last stroke").chromeHint("Undo last stroke")
                    Button {
                        strokes = []
                        store.updateStrokes([], for: card.id, in: boardID)
                    } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(.plain).accessibilityLabel("Clear drawing").chromeHint("Clear drawing")
                }
                Button {
                    if !store.remove(card.id, from: boardID) { browser.showToast("Couldn’t remove the card") }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("Remove \(card.title) from Easel").chromeHint("Remove from Easel")
            }
            .padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
            .contextMenu {
                Button("Rename Card…") { newTitle = card.title; renaming = true }
                Button("Duplicate Card") {
                    if !store.duplicate(card.id, in: boardID) { browser.showToast("Couldn’t duplicate the card") }
                }
                Button("Bring to Front") {
                    if !store.setFront(true, for: card.id, in: boardID) { browser.showToast("Couldn’t reorder the card") }
                }
                Button("Send to Back") {
                    if !store.setFront(false, for: card.id, in: boardID) { browser.showToast("Couldn’t reorder the card") }
                }
                if card.kind == .image {
                    Button("Rotate Image Clockwise") {
                        Task {
                            if !(await store.rotateImage(card.id, in: boardID)) { browser.showToast("Couldn’t rotate the image") }
                        }
                    }.disabled(annotating)
                }
                if card.kind == .note {
                    Menu("Note Color") {
                        ForEach(EaselCard.NoteColor.allCases) { color in
                            Button(color.label) {
                                if !store.setNoteColor(color, for: card.id, in: boardID) { browser.showToast("Couldn’t update the note color") }
                            }
                        }
                    }
                }
            }
            .gesture(DragGesture(minimumDistance: 3).onEnded { store.move(card.id, in: boardID, by: $0.translation) })
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(12)
        }
        .frame(width: min(1000, max(180, card.cardWidth + resizeDelta.width)),
               height: min(800, max(140, card.cardHeight + resizeDelta.height)))
        .background(card.kind == .note ? card.resolvedNoteColor.tint.opacity(0.2) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: card.strokes) { _, value in strokes = value ?? [] }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .updating($resizeDelta) { value, state, _ in state = value.translation }
                    .onEnded { store.resize(card.id, in: boardID, by: $0.translation) })
                .accessibilityLabel("Resize \(card.title)")
                .accessibilityHint("Drag, or use the accessibility actions to change the card size.")
                .accessibilityAction(named: "Make Larger") { store.resize(card.id, in: boardID, by: CGSize(width: 40, height: 30)) }
                .accessibilityAction(named: "Make Smaller") { store.resize(card.id, in: boardID, by: CGSize(width: -40, height: -30)) }
        }
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        .alert("Rename Card", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                if !store.renameCard(card.id, in: boardID, to: newTitle) { browser.showToast("Couldn’t rename the card") }
            }
        }
    }

    private func moveCard(x: CGFloat = 0, y: CGFloat = 0) {
        store.move(card.id, in: boardID, by: CGSize(width: x, height: y))
    }

    @ViewBuilder private var content: some View {
        switch card.kind {
        case .page:
            Button { if let url = card.url { open(url) } } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(card.url?.host() ?? "Saved page").font(.system(size: 13, weight: .medium)).lineLimit(2)
                    Text(card.url?.absoluteString ?? "").font(.system(size: 11, design: .monospaced)).lineLimit(3).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.buttonStyle(.plain)
        case .note:
            TextEditor(text: $noteText).font(.system(size: 13)).scrollContentBackground(.hidden)
                .onChange(of: noteText) { _, value in store.updateText(value, for: card.id, in: boardID) }
        case .image:
            if let url = store.imageURL(named: card.imageName), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { geometry in
                            Rectangle().fill(Color.clear)
                                .overlay { EaselImageStrokes(strokes: strokes + (draftStroke.isEmpty ? [] : [draftStroke])).allowsHitTesting(false) }
                                .contentShape(Rectangle())
                                .allowsHitTesting(annotating)
                                .gesture(DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        guard geometry.size.width > 0, geometry.size.height > 0, draftStroke.count < 4096 else { return }
                                        let point = EaselPoint(x: min(1, max(0, value.location.x / geometry.size.width)),
                                                               y: min(1, max(0, value.location.y / geometry.size.height)))
                                        if let last = draftStroke.last {
                                            let dx = (point.x - last.x) * geometry.size.width
                                            let dy = (point.y - last.y) * geometry.size.height
                                            guard dx * dx + dy * dy >= 4 else { return }
                                        }
                                        draftStroke.append(point)
                                    }
                                    .onEnded { _ in
                                        guard !draftStroke.isEmpty else { return }
                                        strokes.append(draftStroke)
                                        draftStroke = []
                                        store.updateStrokes(strokes, for: card.id, in: boardID)
                                    })
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Image Missing", systemImage: "photo", description: Text("This capture is no longer on this Mac."))
            }
        case .drawing:
            EaselDoodle(strokes: strokes + (draftStroke.isEmpty ? [] : [draftStroke]))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard draftStroke.count < 4096 else { return }
                    let point = EaselPoint(x: value.location.x, y: value.location.y)
                    if let last = draftStroke.last {
                        let dx = point.x - last.x
                        let dy = point.y - last.y
                        guard dx * dx + dy * dy >= 4 else { return }
                    }
                    draftStroke.append(point)
                }
                .onEnded { _ in
                    guard !draftStroke.isEmpty else { return }
                    strokes.append(draftStroke)
                    draftStroke = []
                    store.updateStrokes(strokes, for: card.id, in: boardID)
                })
        }
    }

    private var symbol: String {
        switch card.kind { case .page: "link"; case .note: "note.text"; case .image: "photo"; case .drawing: "scribble" }
    }
}

#if DEBUG
@MainActor
func easelAuditCardView(card: EaselCard, boardID: UUID, store: EaselStore, browser: Browser) -> NSView {
    NSHostingView(rootView: EaselCardView(card: card, boardID: boardID, store: store, open: { _ in }).environment(browser))
}
#endif
