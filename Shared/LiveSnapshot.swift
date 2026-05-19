import Foundation

/// 单个直播间的实时状态，Widget 渲染时直接使用
struct LiveRoom: Codable, Identifiable, Hashable {
    let uid: Int64
    let roomId: Int
    let uname: String
    let face: String?
    let title: String
    /// 0=未开播 1=直播中 2=轮播
    let liveStatus: Int
    let coverURL: String?
    /// 封面在 App Group 容器中的相对路径（Widget 同步读），例如 "covers/12345.jpg"
    let coverPath: String?
    /// 开播时间戳（秒）。未开播时为 0
    let liveStartTime: Int64

    var id: Int64 { uid }
    var isLive: Bool { liveStatus == 1 }
    var liveURLString: String { "https://live.bilibili.com/\(roomId)" }
}

/// 主 App 每轮轮询结束后写入 App Group 的完整快照
struct LiveSnapshot: Codable {
    let generatedAt: Date
    let rooms: [LiveRoom]
    let errorMessage: String?

    var liveRooms: [LiveRoom] { rooms.filter { $0.isLive } }
    var liveCount: Int { liveRooms.count }

    static let placeholder = LiveSnapshot(
        generatedAt: Date(),
        rooms: [
            LiveRoom(uid: 1, roomId: 1, uname: "示例 UP 主",
                     face: nil, title: "占位直播标题",
                     liveStatus: 1, coverURL: nil, coverPath: nil,
                     liveStartTime: Int64(Date().timeIntervalSince1970) - 600)
        ],
        errorMessage: nil
    )

    static let empty = LiveSnapshot(generatedAt: Date(), rooms: [], errorMessage: nil)
}

/// App Group UserDefaults 读写快照
enum SnapshotStore {
    static func save(_ snapshot: LiveSnapshot) {
        guard let defaults = BiliSubShared.sharedDefaults else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: BiliSubShared.snapshotKey)
    }

    static func load() -> LiveSnapshot {
        guard
            let defaults = BiliSubShared.sharedDefaults,
            let data = defaults.data(forKey: BiliSubShared.snapshotKey)
        else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(LiveSnapshot.self, from: data)) ?? .empty
    }
}
