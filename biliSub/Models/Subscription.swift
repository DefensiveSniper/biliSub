import Foundation

/// 用户添加的一个订阅项（不放 App Group；仅主 App 读写）
struct Subscription: Codable, Identifiable, Hashable {
    let roomID: Int
    let uid: Int64
    var uname: String
    var face: String?
    let addedAt: Date

    var id: Int { roomID }

    var liveURLString: String { "https://live.bilibili.com/\(roomID)" }
}
