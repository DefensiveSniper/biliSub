import Foundation

/// 读取当前 bundle（主 App 或 widget appex）的 `embedded.provisionprofile`，返回剩余天数（整数向下取整）
/// 同时编译进两个 target；两者同一次构建签发，到期时间只差秒级
enum ProfileExpiry {

    /// nil = 无法读取（未签名 / 文件缺失 / 解析失败）
    static func daysRemaining() -> Int? {
        guard let expireDate = expirationDate() else { return nil }
        let seconds = expireDate.timeIntervalSince(Date())
        return Int((seconds / 86400.0).rounded(.down))
    }

    static func expirationDate() -> Date? {
        // macOS bundle 的 profile 在 Contents/ 根目录（不在 Resources/ 搜索路径内），
        // url(forResource:) 找不到它，必须按固定相对路径直读
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        guard let data = try? Data(contentsOf: url) else { return nil }

        // provisionprofile 是 CMS 签名过的 plist。找 <plist> ... </plist> 区间即可。
        guard let startRange = data.range(of: Data("<?xml".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8))
        else { return nil }

        let plistBlob = data[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: plistBlob, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return plist["ExpirationDate"] as? Date
    }
}
