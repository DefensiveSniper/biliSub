import Foundation

/// 主 App 负责下载封面到 App Group 容器，Widget 同步读取
enum CoverCache {

    /// 相对于 App Group 容器的路径，例如 "covers/387636363.jpg"。Widget 用于 NSImage(contentsOf:)
    static func relativePath(forUID uid: Int64) -> String {
        "\(BiliSubShared.coverDirName)/\(uid).jpg"
    }

    static func absoluteURL(forUID uid: Int64) -> URL? {
        BiliSubShared.coverDirURL?.appendingPathComponent("\(uid).jpg", isDirectory: false)
    }

    /// 下载封面到 App Group。返回相对路径（成功时）或 nil（失败/跳过）
    ///
    /// - Parameters:
    ///   - uid: 用于文件命名
    ///   - remote: B 站返回的 cover_from_user URL（可能为空）
    ///   - etag: 如果相同 URL 上次已下载过可复用，避免重复请求。传入上一次成功时的 remote URL 即可
    @discardableResult
    static func download(uid: Int64, remote: String?, session: URLSession = .biliDefault) async -> String? {
        guard let remote, !remote.isEmpty, let url = URL(string: remote),
              let dir = BiliSubShared.coverDirURL else { return nil }

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(uid).jpg", isDirectory: false)

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://live.bilibili.com/", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            try data.write(to: dest, options: .atomic)
            return relativePath(forUID: uid)
        } catch {
            return nil
        }
    }

    /// 删除不再被任何订阅引用的封面
    static func prune(keepUIDs: Set<Int64>) {
        guard let dir = BiliSubShared.coverDirURL,
              let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for entry in entries {
            let stem = entry.deletingPathExtension().lastPathComponent
            if let uid = Int64(stem), !keepUIDs.contains(uid) {
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }
}
