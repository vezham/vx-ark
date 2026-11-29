import WebKit

extension WKWebsiteDataStore {
    @MainActor public func clearCachedResources() async {
        await removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                                   WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeFetchCache],
                         modifiedSince: .distantPast)
    }
}
