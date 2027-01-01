import Foundation
import VxSync

public typealias BrowserCloudBridge = PrivateSyncBridge<BrowserSyncSchema>

extension BrowserSyncSchema: PrivateSyncSchema {
    public static let scope = "browser"
    public static let recordType = "ArkBrowserSnapshot"
    public static let eraseNamespace = "ark-cloud-erase/"
    public static var accountChanged: BrowserSyncCoordinatorError { .cloudAccountChanged }
    public static var erased: BrowserSyncCoordinatorError { .cloudErased }

    public static func includes(_ key: String) -> Bool {
        !key.hasPrefix("deviceTabs:") && key != "setting:searchEngine"
    }

    public static var containerIdentifier: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "ArkCloudContainer") as? String,
              id.hasPrefix("iCloud.") else { return nil }
        return id
    }

    public static let peer = UUID(uuidString: "AB8DAC84-2B9B-4540-BE26-7BA7B8A71F15")!
}
