import Foundation

/// Encodes a WebKit archive as MHTML while retaining the frame tree needed to reopen it in WebKit.
/// The private index contains only resource references and display metadata, never HTTP headers.
public enum MHTMLArchive {
    public enum ArchiveError: Error, Equatable { case invalidArchive, tooLarge }

    private static let maxBytes = 128 * 1024 * 1024
    private static let maxResources = 4096
    private static let maxDepth = 32
    private static let indexLocation = "urn:ark:frame-index:v1"

    /// A single serialized resource, plus the original information WebKit needs to rebuild it.
    private struct Resource {
        let bytes: Data
        let location: String
        let mime: String
        let encoding: String?
        let frameName: String?

        var reference: [String: Any] {
            var result: [String: Any] = ["url": location, "mime": mime]
            if let encoding { result["encoding"] = encoding }
            if let frameName { result["frameName"] = frameName }
            return result
        }
    }

    /// MHTML parts contain each resource once per WebKit reference; the index describes which
    /// resources belong to each frame. A duplicate URL gets a distinct private Content-Location,
    /// so the first resource remains the one chosen by ordinary MHTML readers.
    public static func encode(_ archiveData: Data) throws -> Data {
        guard archiveData.count <= maxBytes else { throw ArchiveError.tooLarge }
        guard let archive = try PropertyListSerialization.propertyList(from: archiveData, format: nil) as? [String: Any] else {
            throw ArchiveError.invalidArchive
        }
        var resources: [Resource] = []
        func resourceReference(_ value: Any?) throws -> [String: Any] {
            guard resources.count < maxResources, let data = value as? [String: Any],
                  let url = data["WebResourceURL"] as? String, !url.isEmpty,
                  !url.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  let bytes = data["WebResourceData"] as? Data else { throw ArchiveError.invalidArchive }
            let candidate = data["WebResourceMIMEType"] as? String ?? "application/octet-stream"
            let mime = isToken(candidate, allowed: "/.+-_") ? candidate : "application/octet-stream"
            let candidateEncoding = data["WebResourceTextEncodingName"] as? String
            let encoding = candidateEncoding.flatMap { isToken($0, allowed: "._-") ? $0 : nil }
            let resource = Resource(bytes: bytes, location: url, mime: mime, encoding: encoding,
                                    frameName: data["WebResourceFrameName"] as? String)
            let id = resources.count
            resources.append(resource)
            var reference = resource.reference
            reference["id"] = id
            return reference
        }
        func frame(_ value: [String: Any], depth: Int) throws -> [String: Any] {
            guard depth <= maxDepth else { throw ArchiveError.invalidArchive }
            let main = try resourceReference(value["WebMainResource"])
            let subresources = try (value["WebSubresources"] as? [[String: Any]] ?? []).map { try resourceReference($0) }
            let children = try (value["WebSubframeArchives"] as? [[String: Any]] ?? []).map { try frame($0, depth: depth + 1) }
            return ["main": main, "resources": subresources, "frames": children]
        }
        let tree = try frame(archive, depth: 0)
        guard let main = resources.first else { throw ArchiveError.invalidArchive }
        let index = try PropertyListSerialization.data(fromPropertyList: ["version": 1, "root": tree], format: .binary, options: 0)
        let boundary = "----ArkMHTML-" + UUID().uuidString
        var output = Data()
        func append(_ text: String) { output.append(contentsOf: text.utf8) }
        func part(_ bytes: Data, mime: String, location: String, encoding: String?, id: String) {
            append("--\(boundary)\r\nContent-Type: \(mime)")
            if let encoding { append("; charset=\"\(encoding)\"") }
            append("\r\nContent-Transfer-Encoding: base64\r\nContent-Location: \(location)\r\nContent-ID: <\(id)>\r\n\r\n")
            append(bytes.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]))
            append("\r\n")
        }
        append("From: <Saved by Ark>\r\nSnapshot-Content-Location: \(main.location)\r\nMIME-Version: 1.0\r\n")
        append("Content-Type: multipart/related; type=\"\(main.mime)\"; boundary=\"\(boundary)\"\r\n\r\n")
        var seen = Set<String>()
        for (id, resource) in resources.enumerated() {
            let location = seen.insert(resource.location).inserted ? resource.location : "urn:ark:duplicate:\(id)"
            part(resource.bytes, mime: resource.mime, location: location, encoding: resource.encoding, id: "ark-resource-\(id)")
        }
        part(index, mime: "application/x-ark-frame-index", location: indexLocation, encoding: nil, id: "ark-frame-index")
        append("--\(boundary)--\r\n")
        return output
    }

    /// Reconstructs an Ark-authored archive. Other MHTML files return nil so callers can use
    /// their ordinary format handling; malformed Ark archives throw rather than loading partial data.
    public static func webArchive(from data: Data) throws -> Data? {
        guard data.count <= maxBytes * 2 else { throw ArchiveError.tooLarge }
        guard let source = String(data: data, encoding: .utf8),
              source.hasPrefix("From: <Saved by Ark>\r\n") else { return nil }
        guard let headerEnd = source.range(of: "\r\n\r\n"),
              let boundaryStart = source[..<headerEnd.lowerBound].range(of: "boundary=\"----ArkMHTML-")?.upperBound,
              let boundaryEnd = source[boundaryStart...].firstIndex(of: "\"") else { throw ArchiveError.invalidArchive }
        let boundary = "----ArkMHTML-" + source[boundaryStart..<boundaryEnd]
        guard UUID(uuidString: String(source[boundaryStart..<boundaryEnd])) != nil else { throw ArchiveError.invalidArchive }
        let delimiter = "--\(boundary)"
        let contents = source[headerEnd.upperBound...]
        guard contents.hasPrefix(delimiter) else { throw ArchiveError.invalidArchive }
        var parts: [Substring] = []
        var cursor = contents.index(contents.startIndex, offsetBy: delimiter.count)
        while let next = contents.range(of: delimiter, range: cursor..<contents.endIndex) {
            guard parts.count < maxResources + 1 else { throw ArchiveError.invalidArchive }
            parts.append(contents[cursor..<next.lowerBound])
            cursor = next.upperBound
        }
        guard !parts.isEmpty, contents[cursor...] == "--\r\n" else { throw ArchiveError.invalidArchive }
        var resources: [Int: Data] = [:]
        var index: Data?
        for raw in parts {
            guard raw.hasPrefix("\r\n"), raw.hasSuffix("\r\n"),
                  let prefix = raw.range(of: "\r\n", options: .anchored),
                  let suffix = raw.range(of: "\r\n", options: [.anchored, .backwards]),
                  let split = raw.range(of: "\r\n\r\n"), prefix.upperBound <= split.lowerBound,
                  split.upperBound <= suffix.lowerBound else { throw ArchiveError.invalidArchive }
            let headers = raw[prefix.upperBound..<split.lowerBound].components(separatedBy: "\r\n")
            guard headers.contains("Content-Transfer-Encoding: base64"),
                  let idHeader = headers.first(where: { $0.hasPrefix("Content-ID: <") && $0.hasSuffix(">") }) else {
                throw ArchiveError.invalidArchive
            }
            let id = String(idHeader.dropFirst("Content-ID: <".count).dropLast())
            let body = raw[split.upperBound..<suffix.lowerBound]
            var base64 = String()
            base64.reserveCapacity(body.utf8.count)
            for scalar in body.unicodeScalars {
                if scalar == "\r" || scalar == "\n" { continue }
                let byte = scalar.value
                guard (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                        || byte == 43 || byte == 47 || byte == 61 else {
                    throw ArchiveError.invalidArchive
                }
                base64.unicodeScalars.append(scalar)
            }
            guard let bytes = Data(base64Encoded: base64) else { throw ArchiveError.invalidArchive }
            if id == "ark-frame-index" {
                guard index == nil, headers.contains("Content-Location: \(indexLocation)") else { throw ArchiveError.invalidArchive }
                index = bytes
            } else {
                guard id.hasPrefix("ark-resource-"), let number = Int(id.dropFirst("ark-resource-".count)),
                      (0..<maxResources).contains(number), resources[number] == nil else { throw ArchiveError.invalidArchive }
                resources[number] = bytes
            }
        }
        guard let index, let manifest = try PropertyListSerialization.propertyList(from: index, format: nil) as? [String: Any],
              manifest["version"] as? Int == 1, let root = manifest["root"] as? [String: Any] else { throw ArchiveError.invalidArchive }
        var consumed = Set<Int>()
        func resource(_ value: Any?) throws -> [String: Any] {
            guard let reference = value as? [String: Any], let id = reference["id"] as? Int,
                  let bytes = resources[id], consumed.insert(id).inserted,
                  let url = reference["url"] as? String, !url.isEmpty,
                  !url.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  let mime = reference["mime"] as? String, isToken(mime, allowed: "/.+-_") else { throw ArchiveError.invalidArchive }
            var result: [String: Any] = ["WebResourceURL": url, "WebResourceMIMEType": mime, "WebResourceData": bytes]
            if let encoding = reference["encoding"] as? String {
                guard isToken(encoding, allowed: "._-") else { throw ArchiveError.invalidArchive }
                result["WebResourceTextEncodingName"] = encoding
            }
            if let name = reference["frameName"] as? String { result["WebResourceFrameName"] = name }
            return result
        }
        func frame(_ value: [String: Any], depth: Int) throws -> [String: Any] {
            guard depth <= maxDepth, let subresources = value["resources"] as? [[String: Any]],
                  let frames = value["frames"] as? [[String: Any]] else { throw ArchiveError.invalidArchive }
            return ["WebMainResource": try resource(value["main"]),
                    "WebSubresources": try subresources.map { try resource($0) },
                    "WebSubframeArchives": try frames.map { try frame($0, depth: depth + 1) }]
        }
        let rebuilt = try frame(root, depth: 0)
        guard consumed.count == resources.count else { throw ArchiveError.invalidArchive }
        return try PropertyListSerialization.data(fromPropertyList: rebuilt, format: .binary, options: 0)
    }

    private static func isToken(_ value: String, allowed: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || allowed.contains($0)) }
    }
}
