import BrowserCore
import BrowserEngine
import Foundation

/// Recognizes a GitHub creation form followed by its result in the same tab.
@MainActor
struct GitHubPullCreation {
    private let sourcePath: [String]
    private let repository: [String]
    private let spaceID: UUID
    private let profileRevision: UInt64
    private let folderIDs: [UUID]
    private let expires = ContinuousClock.now.advanced(by: .seconds(120))

    init?(request: NavigationRequest, in space: Space) {
        guard !space.isPrivate, request.kind == .formSubmit, request.method == "POST",
              request.isMainFrame, request.sourceIsMainFrame, !request.wantsNewTab,
              let source = request.formSourceURL, let origin = Self.path(source), origin.count >= 3,
              origin[2] == "compare" || origin.dropFirst(2).starts(with: ["pull", "new"]),
              let target = Self.path(request.url), target.count >= 3,
              [["pull", "create"], ["pulls"]].contains(Array(target.dropFirst(2))) else { return nil }
        let activeFolders = space.automaticGitHubFolderIDs
        guard !activeFolders.isEmpty || !space.pinFolders.contains(where: { $0.feed?.isGitHubPullRequests == true }) else { return nil }
        sourcePath = origin
        repository = Array(target.prefix(2))
        spaceID = space.id
        profileRevision = space.websiteProfileRevision
        folderIDs = activeFolders
    }

    /// WebKit can report the GET after a 303 as another form submission.
    func acceptsRedirect(_ request: NavigationRequest) -> Bool {
        guard request.method == "GET", request.isMainFrame, request.sourceIsMainFrame, !request.wantsNewTab,
              .now < expires, resultURL(request.url) != nil else { return false }
        switch request.kind {
        case .formSubmit: return request.formSourceURL.flatMap(Self.path) == sourcePath
        case .other: return true
        default: return false
        }
    }

    func recordResult(_ url: URL, status: Int?, title: String, in space: Space) -> Bool {
        guard let status, (200..<300).contains(status), .now < expires, !space.isPrivate,
              space.id == spaceID, space.websiteProfileRevision == profileRevision,
              let canonical = resultURL(url) else { return false }
        if folderIDs.isEmpty {
            guard !space.pinFolders.contains(where: { $0.feed?.isGitHubPullRequests == true }) else { return false }
            return space.recordCreatedGitHubPullRequest(canonical, title: title, expectedFolderID: nil)
        }
        var changed = false
        for id in folderIDs {
            if space.recordCreatedGitHubPullRequest(canonical, title: title, expectedFolderID: id) { changed = true }
        }
        return changed
    }

    private func resultURL(_ url: URL) -> URL? {
        guard let path = Self.path(url), path.count == 4, path.starts(with: repository), path[2] == "pull",
              let number = UInt64(path[3]), number > 0, String(number) == path[3] else { return nil }
        return URL(string: "https://github.com/" + path.joined(separator: "/"))
    }

    private static func path(_ url: URL) -> [String]? {
        guard url.scheme?.lowercased() == "https", url.host()?.lowercased() == "github.com",
              url.port == nil || url.port == 443, url.user == nil, url.password == nil else { return nil }
        return url.path(percentEncoded: true).lowercased().split(separator: "/").map(String.init)
    }
}
