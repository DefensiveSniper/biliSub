import Foundation

/// App Group 与 Widget 相关的常量，主 App 与 Widget 都依赖这里
enum BiliSubShared {
    static let appGroupID = "group.com.bilisub.shared"
    static let widgetKind = "biliSubWidget"
    static let snapshotKey = "live_snapshot"
    static let coverDirName = "covers"

    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static var sharedContainerURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var coverDirURL: URL? {
        sharedContainerURL?.appendingPathComponent(coverDirName, isDirectory: true)
    }
}
