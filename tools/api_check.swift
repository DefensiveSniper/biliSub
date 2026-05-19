// M1 验证脚本：打一次真实 B 站 API，确认 BiliClient 行为正确
// 用法:
//   swift tools/api_check.swift <room_id> [room_id2 ...]
// 例:
//   swift tools/api_check.swift 21013446 24397753

import Foundation

// 把主 App 的源文件以 @_documentation / @_exported 方式搬进来最简洁，
// 但作为单文件脚本，直接内联复制依赖的类型更可控 —— 这里改用运行 `swift run` 也可。
// 因此脚本自带 BiliClient 的精简副本；一旦主 App 行为发生变化，需同步改动这里，
// 或用 `swift build` 把 biliSub 目录作为 SwiftPM target 引入。

// ─── 复用主 App 的 BiliClient（逐字从 biliSub/Services/BiliClient.swift 复制） ───

struct BiliClient {
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private static let referer = "https://live.bilibili.com/"
    private static let requestTimeout: TimeInterval = 10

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
    }

    static func parseRoomID(from input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if let v = Int(trimmed), v > 0 { return v }
        let pattern = #"live\.bilibili\.com/(\d+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           match.numberOfRanges >= 2,
           let range = Range(match.range(at: 1), in: trimmed) {
            return Int(trimmed[range])
        }
        return nil
    }

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = nil
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    struct RoomBaseInfo: Decodable {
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

    func fetchRoomBaseInfo(roomID: Int) async throws -> RoomBaseInfo {
        guard roomID > 0 else { throw BiliError.invalidInput("room_id=\(roomID)") }
        var components = URLComponents(string: "https://api.live.bilibili.com/xlive/web-room/v1/index/getRoomBaseInfo")!
        components.queryItems = [
            URLQueryItem(name: "room_ids", value: String(roomID)),
            URLQueryItem(name: "req_biz", value: "web_room_componet"),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.referer, forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        try Self.ensureHTTPOK(response)

        struct Envelope: Decodable { let code: Int; let message: String; let data: Payload? }
        struct Payload: Decodable {
            let byRoomIds: [String: RoomBaseInfo]
            enum CodingKeys: String, CodingKey { case byRoomIds = "by_room_ids" }
        }
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard env.code == 0 else { throw BiliError.apiError(code: env.code, message: env.message) }
        let byRoomIds = env.data?.byRoomIds ?? [:]
        if let info = byRoomIds[String(roomID)] { return info }
        if let first = byRoomIds.values.first { return first }
        throw BiliError.decoding("by_room_ids 为空（room_id=\(roomID) 可能不存在）")
    }

    struct LiveStatus: Decodable {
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

    func fetchLiveStatus(uids: [Int64]) async throws -> [Int64: LiveStatus] {
        guard !uids.isEmpty else { return [:] }
        let url = URL(string: "https://api.live.bilibili.com/room/v1/Room/get_status_info_by_uids")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(Self.referer, forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["uids": uids])

        let (data, response) = try await session.data(for: request)
        try Self.ensureHTTPOK(response)

        struct Envelope: Decodable { let code: Int; let message: String; let data: [String: LiveStatus]? }
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        guard env.code == 0 else { throw BiliError.apiError(code: env.code, message: env.message) }
        var out: [Int64: LiveStatus] = [:]
        for (k, v) in env.data ?? [:] { if let i = Int64(k) { out[i] = v } }
        return out
    }

    private static func ensureHTTPOK(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw BiliError.httpStatus(-1) }
        guard (200..<300).contains(http.statusCode) else { throw BiliError.httpStatus(http.statusCode) }
    }
}

// ─── 脚本入口 ───

@main
enum APICheck {
    static func main() async {
        let args = CommandLine.arguments.dropFirst()
        guard !args.isEmpty else {
            print("用法: swift tools/api_check.swift <room_id_or_url> [<room_id_or_url> ...]")
            exit(1)
        }

        let roomIDs: [Int] = args.compactMap { BiliClient.parseRoomID(from: $0) }
        guard !roomIDs.isEmpty else {
            print("❌ 无法从输入中解析出 room_id: \(Array(args))")
            exit(1)
        }

        let client = BiliClient()

        // Step 1: getRoomBaseInfo（新增订阅路径）
        print("── [1] getRoomBaseInfo  room_ids=\(roomIDs) ──")
        var uids: [Int64] = []
        for rid in roomIDs {
            do {
                let info = try await client.fetchRoomBaseInfo(roomID: rid)
                let status = ["未开播", "直播中", "轮播"][min(info.liveStatus, 2)]
                print("  room=\(rid) -> uid=\(info.uid) uname=\(info.uname) status=\(status) title=\"\(info.title)\"")
                uids.append(info.uid)
            } catch {
                print("  room=\(rid) -> ❌ \(error.localizedDescription)")
            }
        }
        guard !uids.isEmpty else { exit(2) }

        // Step 2: get_status_info_by_uids（轮询路径）
        print("── [2] get_status_info_by_uids  uids=\(uids) ──")
        do {
            let map = try await client.fetchLiveStatus(uids: uids)
            for uid in uids {
                if let s = map[uid] {
                    let status = ["未开播", "直播中", "轮播"][min(s.liveStatus, 2)]
                    print("  uid=\(uid) uname=\(s.uname) room=\(s.roomId) status=\(status) live_time=\(s.liveTime)")
                } else {
                    print("  uid=\(uid) -> (not in response)")
                }
            }
        } catch {
            print("  ❌ \(error.localizedDescription)")
            exit(3)
        }

        print("✅ M1 验证通过")
    }
}
