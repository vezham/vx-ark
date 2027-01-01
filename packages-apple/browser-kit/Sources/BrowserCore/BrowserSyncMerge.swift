import VxSync

public typealias BrowserSyncEntry = SyncEntry
public typealias BrowserSyncFile = SyncFile
public typealias BrowserSyncMerge = SyncMerge<BrowserSyncSchema>

public enum BrowserSyncSchema: SyncSchema {
    public static let namespace = "ark-browser"

    public static func isOrderedCollection(_ key: String) -> Bool { key.hasPrefix("openOrder:") }
    public static func tracksRecreation(_ key: String) -> Bool {
        key.hasPrefix("openTab:") || key.hasPrefix("archived:") || key.hasPrefix("visit:")
    }
}
