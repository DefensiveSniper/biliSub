import Foundation
import Combine

/// 订阅列表的持久化：~/Library/Application Support/biliSub/subscriptions.json
///
/// 不走 App Group，Widget 不需要读写这里 —— Widget 只消费 live_snapshot
@MainActor
final class SubscriptionStore: ObservableObject {
    @Published private(set) var items: [Subscription] = []

    private let fileURL: URL

    init(fileURL: URL = SubscriptionStore.defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    // MARK: - 路径

    nonisolated static func defaultFileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("biliSub", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("subscriptions.json", isDirectory: false)
    }

    // MARK: - 读写

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            items = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        items = (try? decoder.decode([Subscription].self, from: data)) ?? []
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - CRUD

    /// 是否已包含该房间
    func contains(roomID: Int) -> Bool {
        items.contains { $0.roomID == roomID }
    }

    func add(_ sub: Subscription) {
        if let idx = items.firstIndex(where: { $0.roomID == sub.roomID }) {
            // 已存在 → 更新 uname/face 等可变字段，保留 addedAt
            items[idx].uname = sub.uname
            items[idx].face = sub.face
        } else {
            items.append(sub)
        }
        persist()
    }

    func remove(roomID: Int) {
        items.removeAll { $0.roomID == roomID }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    var uids: [Int64] { items.map(\.uid) }
}
