import Foundation

/// 封装 biliSub 需要的两个直播 API 端点
///
/// 规则（PLAN §3.2）：
/// - UA + Referer 必带；**不要带 cookie**
/// - 轮询 ≥ 30s；`code != 0` 或 HTTP 412 需走外层指数退避
/// - `getRoomBaseInfo` 只在新增订阅时调用，不进轮询
/// - 请求超时 10s
struct BiliClient {

    // MARK: - 常量

    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private static let referer = "https://live.bilibili.com/"
    private static let requestTimeout: TimeInterval = 10

    // MARK: - 错误

    enum BiliError: Error, LocalizedError {
        case httpStatus(Int)
        case apiError(code: Int, message: String)
        case decoding(String)
        case invalidInput(String)

        var errorDescription: String? {
            switch self {
            case .httpStatus(let code): return "HTTP \(code)"
            case .apiError(let code, let msg): return "API code=\(code) msg=\(msg)"
            case .decoding(let s): return "解析失败: \(s)"
            case .invalidInput(let s): return "无效输入: \(s)"
            }
        }

        /// 是否属于风控类错误，应触发外层指数退避
        var shouldBackoff: Bool {
            switch self {
            case .httpStatus(let code): return code == 412 || code == 429 || code >= 500
            case .apiError: return true
            default: return false
            }
        }
    }

    // MARK: - 共享 URLSession

    private let session: URLSession

    init(session: URLSession = .biliDefault) {
        self.session = session
    }

    // MARK: - 房间号 / URL 解析

    /// 从用户输入里抽出 room_id。支持：
    /// - `https://live.bilibili.com/12345`
    /// - `https://live.bilibili.com/12345?xxx`
    /// - 纯数字 `12345`
    static func parseRoomID(from input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let v = Int(trimmed), v > 0 { return v }
        // 抓取 live.bilibili.com/ 后面的第一段数字
        let pattern = #"live\.bilibili\.com/(\d+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           match.numberOfRanges >= 2,
           let range = Range(match.range(at: 1), in: trimmed) {
            return Int(trimmed[range])
        }
        return nil
    }

    // MARK: - 新增订阅时调用（/getRoomBaseInfo）

    struct RoomBaseInfo: Decodable, Equatable {
        let uid: Int64
        let uname: String
        let title: String
        let liveStatus: Int
        let cover: String?
        let roomId: Int

        enum CodingKeys: String, CodingKey {
            case uid, uname, title
            case liveStatus = "live_status"
            case cover
            case roomId = "room_id"
        }
    }

    /// 通过 room_id 解析直播间基础信息（取 uid / uname / 封面等）
    func fetchRoomBaseInfo(roomID: Int) async throws -> RoomBaseInfo {
        guard roomID > 0 else { throw BiliError.invalidInput("room_id=\(roomID)") }

        var components = URLComponents(string: "https://api.live.bilibili.com/xlive/web-room/v1/index/getRoomBaseInfo")!
        components.queryItems = [
            URLQueryItem(name: "room_ids", value: String(roomID)),
            URLQueryItem(name: "req_biz", value: "web_room_componet"),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = Self.requestTimeout
        Self.applyDefaultHeaders(to: &request)

        let (data, response) = try await session.data(for: request)
        try Self.ensureHTTPOK(response)

        struct Envelope: Decodable {
            let code: Int
            let message: String
            let data: Payload?
        }
        struct Payload: Decodable {
            let byRoomIds: [String: RoomBaseInfo]
            enum CodingKeys: String, CodingKey { case byRoomIds = "by_room_ids" }
        }

        let decoder = JSONDecoder()
        let env: Envelope
        do {
            env = try decoder.decode(Envelope.self, from: data)
        } catch {
            throw BiliError.decoding(String(describing: error))
        }
        guard env.code == 0 else { throw BiliError.apiError(code: env.code, message: env.message) }

        // by_room_ids 的 key 是**真实** room_id，不是用户输入的 short_id。
        // 当用户输入"靓号"（如 1746 → 真实 3990387）时，直接按原 key 查会 miss。
        // 单 room_id 请求，返回 map 至多一条 —— 直接取首项即可。
        let byRoomIds = env.data?.byRoomIds ?? [:]
        if let info = byRoomIds[String(roomID)] { return info }
        if let first = byRoomIds.values.first { return first }
        throw BiliError.decoding("by_room_ids 为空（room_id=\(roomID) 可能不存在）")
    }

    // MARK: - 轮询用批量查直播状态（/get_status_info_by_uids）

    struct LiveStatus: Decodable, Equatable {
        let uid: Int64
        let title: String
        let roomId: Int
        let liveStatus: Int
        let coverFromUser: String?
        let uname: String
        let face: String?
        let liveTime: Int64

        enum CodingKeys: String, CodingKey {
            case uid, title, uname, face
            case roomId = "room_id"
            case liveStatus = "live_status"
            case coverFromUser = "cover_from_user"
            case liveTime = "live_time"
        }
    }

    /// 批量查询直播状态。返回 key=uid 字符串 → LiveStatus 的字典
    func fetchLiveStatus(uids: [Int64]) async throws -> [Int64: LiveStatus] {
        guard !uids.isEmpty else { return [:] }

        let url = URL(string: "https://api.live.bilibili.com/room/v1/Room/get_status_info_by_uids")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        Self.applyDefaultHeaders(to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = ["uids": uids]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        try Self.ensureHTTPOK(response)

        struct Envelope: Decodable {
            let code: Int
            let message: String
            let data: [String: LiveStatus]?
        }
        let decoder = JSONDecoder()
        let env: Envelope
        do {
            env = try decoder.decode(Envelope.self, from: data)
        } catch {
            throw BiliError.decoding(String(describing: error))
        }
        guard env.code == 0 else { throw BiliError.apiError(code: env.code, message: env.message) }

        var out: [Int64: LiveStatus] = [:]
        for (key, value) in env.data ?? [:] {
            if let k = Int64(key) { out[k] = value }
        }
        return out
    }

    // MARK: - Helpers

    private static func applyDefaultHeaders(to request: inout URLRequest) {
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        // 明确不带 cookie：使用一个不共享 HTTPCookieStorage 的 session（见下方扩展）
    }

    private static func ensureHTTPOK(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw BiliError.httpStatus(-1)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw BiliError.httpStatus(http.statusCode)
        }
    }
}

extension URLSession {
    /// 为 biliSub 定制：不共享 cookie，10s 超时
    static let biliDefault: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = nil
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()
}
