import Foundation
import AppKit
import Combine

/// 用户选择用哪个浏览器打开直播链接。
/// 列表通过 LaunchServices 查询所有能处理 https 的应用，
/// 选择持久化在标准 UserDefaults（仅主 App 可见 / 写入；Widget 仅通过 URL Scheme 转发）。
@MainActor
final class BrowserPreference: ObservableObject {
    static let shared = BrowserPreference()

    struct Browser: Identifiable, Hashable {
        let bundleID: String
        let name: String
        let url: URL
        var id: String { bundleID }
    }

    /// nil = 跟随系统默认浏览器
    @Published var selectedBundleID: String?

    /// 已安装、能处理 https 的浏览器（按本地化名排序）
    @Published private(set) var available: [Browser] = []

    private static let defaultsKey = "biliSub.preferredBrowserBundleID"

    private init() {
        self.selectedBundleID = UserDefaults.standard.string(forKey: Self.defaultsKey)
        refresh()
    }

    /// 重新扫描已安装浏览器
    func refresh() {
        available = Self.discoverBrowsers()
        // 用户曾经选过、但应用被卸载 → 退回系统默认
        if let chosen = selectedBundleID,
           !available.contains(where: { $0.bundleID == chosen }) {
            selectedBundleID = nil
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
        }
    }

    /// 设置（或清空）首选浏览器
    func setSelection(_ bundleID: String?) {
        selectedBundleID = bundleID
        if let id = bundleID {
            UserDefaults.standard.set(id, forKey: Self.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
        }
    }

    /// 用首选浏览器打开 URL；选中失败则回退系统默认。
    func open(_ url: URL) {
        if let id = selectedBundleID,
           let browser = available.first(where: { $0.bundleID == id }) {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: browser.url,
                                    configuration: cfg) { _, error in
                if error != nil {
                    DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                }
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 发现已安装浏览器

    private static func discoverBrowsers() -> [Browser] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        let urls = LSCopyApplicationURLsForURL(probe as CFURL, .viewer)?
            .takeRetainedValue() as? [URL] ?? []

        var seen = Set<String>()
        var result: [Browser] = []
        for url in urls {
            guard let bundle = Bundle(url: url),
                  let bid = bundle.bundleIdentifier,
                  !seen.contains(bid) else { continue }
            seen.insert(bid)
            let name = (FileManager.default.displayName(atPath: url.path) as NSString)
                .deletingPathExtension
            result.append(Browser(bundleID: bid, name: name, url: url))
        }
        result.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return result
    }
}
