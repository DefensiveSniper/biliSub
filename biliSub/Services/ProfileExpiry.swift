import Foundation

/// 读取主 App 的 `embedded.provisionprofile`，返回剩余天数（整数向下取整）
enum ProfileExpiry {

    /// nil = 无法读取（未签名 / 文件缺失 / 解析失败）
    static func daysRemaining() -> Int? {
        guard let expireDate = expirationDate() else { return nil }
        let seconds = expireDate.timeIntervalSince(Date())
        return Int((seconds / 86400.0).rounded(.down))
    }

    static func expirationDate() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "provisionprofile"),
              let data = try? Data(contentsOf: url)
        else { return nil }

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
