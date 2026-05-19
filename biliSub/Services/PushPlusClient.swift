import Foundation
import Combine

/// PushPlus 微信推送客户端。POST https://www.pushplus.plus/send
///
/// 触发点：
/// - `Notifier.diffAndNotify` 检测到开播/下播 → `notifyStart` / `notifyStop`
/// - 设置面板手动「测试」「立即推送当前状态」
///
/// Token 与开关保存在主 App 的 UserDefaults（不进 App Group，Widget 不需要）。
@MainActor
final class PushPlusClient: ObservableObject {
    static let shared = PushPlusClient()

    @Published var token: String {
        didSet { UserDefaults.standard.set(token, forKey: Self.tokenKey) }
    }
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey) }
    }
    @Published var notifyOnStart: Bool {
        didSet { UserDefaults.standard.set(notifyOnStart, forKey: Self.startKey) }
    }
    @Published var notifyOnStop: Bool {
        didSet { UserDefaults.standard.set(notifyOnStop, forKey: Self.stopKey) }
    }
    @Published private(set) var lastError: String?
    @Published private(set) var lastSentAt: Date?

    private static let tokenKey = "pushplus.token"
    private static let enabledKey = "pushplus.enabled"
    private static let startKey = "pushplus.notifyOnStart"
    private static let stopKey = "pushplus.notifyOnStop"
    private static let endpoint = URL(string: "https://www.pushplus.plus/send")!
    private static let requestTimeout: TimeInterval = 10

    /// 首次启动 / 用户清空 token 时回退的默认值，来自 `.env` 的 `PUSHPLUS_TOKEN`。
    /// `.env` 由 `build.sh` 在安装时同步到 `~/Library/Application Support/biliSub/.env`。
    private static var defaultToken: String { Env.string("PUSHPLUS_TOKEN") ?? "" }

    init(defaults: UserDefaults = .standard) {
        let storedToken = defaults.string(forKey: Self.tokenKey)
        self.token = (storedToken?.isEmpty == false) ? storedToken! : Self.defaultToken
        self.enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        self.notifyOnStart = defaults.object(forKey: Self.startKey) as? Bool ?? true
        self.notifyOnStop = defaults.object(forKey: Self.stopKey) as? Bool ?? false
    }

    // MARK: - 通用发送

    @discardableResult
    func send(title: String, content: String, template: String = "html") async -> Bool {
        guard enabled else { return false }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            lastError = "PushPlus token 未设置"
            return false
        }

        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = Self.requestTimeout

        let body: [String: Any] = [
            "token": trimmedToken,
            "title": title,
            "content": content,
            "template": template,
            "channel": "wechat"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                lastError = "PushPlus: 无 HTTP 响应"
                return false
            }
            guard (200..<300).contains(http.statusCode) else {
                lastError = "PushPlus HTTP \(http.statusCode)"
                return false
            }
            struct Resp: Decodable { let code: Int; let msg: String? }
            if let r = try? JSONDecoder().decode(Resp.self, from: data), r.code != 200 {
                lastError = "PushPlus code=\(r.code) msg=\(r.msg ?? "")"
                return false
            }
            lastError = nil
            lastSentAt = Date()
            return true
        } catch {
            lastError = "PushPlus: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Notifier 钩子

    func notifyStart(_ room: LiveRoom) async {
        guard notifyOnStart else { return }
        let safeTitle = Self.htmlEscape(room.title.isEmpty ? "（无标题）" : room.title)
        let safeName = Self.htmlEscape(room.uname)
        var body = "<h3>\(safeName) 开播了</h3>"
        body += "<p><b>\(safeTitle)</b></p>"
        if let cover = room.coverURL, !cover.isEmpty {
            // 直连 hdslb.com 在 WeChat 内嵌 webview 里会裂图（域名/防盗链/CSP 综合原因）。
            // 走 images.weserv.nl 代理一道，输出仍是 jpeg，能在 WeChat 里正常渲染。
            let proxied = Self.proxiedImageURL(cover)
            body += "<p><img src=\"\(proxied)\" referrerpolicy=\"no-referrer\" style=\"max-width:100%;border-radius:6px\"/></p>"
        }
        body += "<p><a href=\"\(room.liveURLString)\">前往直播间 →</a></p>"
        await send(title: "🔴 \(room.uname) 开播了", content: body)
    }

    func notifyStop(_ room: LiveRoom) async {
        guard notifyOnStop else { return }
        let safeName = Self.htmlEscape(room.uname)
        let body = "<p>\(safeName) 已结束直播。</p>"
        await send(title: "⚪️ \(room.uname) 已下播", content: body)
    }

    // MARK: - 手动推送当前状态

    @discardableResult
    func sendStatusSummary(snapshot: LiveSnapshot, subscriptionCount: Int) async -> Bool {
        let live = snapshot.liveRooms
        let title = live.isEmpty
            ? "biliSub · 当前无人直播"
            : "biliSub · \(live.count) 人直播中"

        var body = "<p>订阅 \(subscriptionCount) 个 · 在播 <b>\(live.count)</b> 个</p>"
        if live.isEmpty {
            body += "<p>所有订阅当前均未开播。</p>"
        } else {
            body += "<ul>"
            for r in live {
                let t = Self.htmlEscape(r.title.isEmpty ? "（无标题）" : r.title)
                let n = Self.htmlEscape(r.uname)
                body += "<li><b>\(n)</b> · <a href=\"\(r.liveURLString)\">\(t)</a></li>"
            }
            body += "</ul>"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let ts = formatter.string(from: snapshot.generatedAt)
        body += "<p style=\"color:#888;font-size:12px\">数据时间：\(ts)</p>"

        return await send(title: title, content: body)
    }

    // MARK: - Helpers

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// 把任意 http(s) 图片 URL 包一层 `images.weserv.nl` 代理。
    /// weserv 会主动拉源图并以 jpeg/webp 重新发出，绕开 WeChat 对部分外链域的限制。
    private static func proxiedImageURL(_ url: String) -> String {
        var stripped = url
        for prefix in ["https://", "http://", "//"] {
            if stripped.hasPrefix(prefix) { stripped.removeFirst(prefix.count); break }
        }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?#"))
        let encoded = stripped.addingPercentEncoding(withAllowedCharacters: allowed) ?? stripped
        return "https://images.weserv.nl/?url=\(encoded)"
    }
}
