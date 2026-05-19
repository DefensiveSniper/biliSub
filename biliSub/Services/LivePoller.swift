import Foundation
import WidgetKit

/// 30s 轮询主循环。每次：查询状态 → 下载新封面 → 写快照 → 刷新 Widget
///
/// 失败语义（PLAN §3.2）：
/// - `code != 0` 或 HTTP 412/429/5xx → 指数退避（30s → 60 → 120 → 240 → 300s 封顶）
/// - 成功即重置退避间隔
@MainActor
final class LivePoller: ObservableObject {
    @Published private(set) var lastSnapshot: LiveSnapshot = SnapshotStore.load()
    @Published private(set) var lastError: String?
    @Published private(set) var isRunning = false

    private let store: SubscriptionStore
    private let client: BiliClient
    private var task: Task<Void, Never>?

    /// 正常轮询间隔 30s（PLAN §3.2 硬下限）
    private let baseInterval: TimeInterval = 30
    private let maxInterval: TimeInterval = 300
    private var currentInterval: TimeInterval

    init(store: SubscriptionStore, client: BiliClient = BiliClient()) {
        self.store = store
        self.client = client
        self.currentInterval = baseInterval
    }

    // MARK: - 生命周期

    func start() {
        guard task == nil else { return }
        isRunning = true
        task = Task { [weak self] in
            await self?.loop()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    /// 外部立即触发一次轮询（例如用户刚新增一个订阅）
    func poke() {
        Task { [weak self] in
            await self?.pollOnce()
        }
    }

    // MARK: - 主循环

    private func loop() async {
        while !Task.isCancelled {
            await pollOnce()
            let sleepSec = currentInterval
            try? await Task.sleep(nanoseconds: UInt64(sleepSec * 1_000_000_000))
        }
    }

    /// 单次轮询。对外暴露为 `poke()` 的底层
    private func pollOnce() async {
        let uids = store.uids
        guard !uids.isEmpty else {
            let snap = LiveSnapshot(generatedAt: Date(), rooms: [], errorMessage: nil)
            writeSnapshot(snap)
            lastError = nil
            resetBackoff()
            return
        }

        do {
            let statusMap = try await client.fetchLiveStatus(uids: uids)
            // 以订阅顺序构造房间列表，缺失的状态降级为"未开播"
            var rooms: [LiveRoom] = []
            var newCovers: [(Int64, String?)] = []
            for sub in store.items {
                if let s = statusMap[sub.uid] {
                    let relPath = CoverCache.relativePath(forUID: sub.uid)
                    let hasExisting = CoverCache.absoluteURL(forUID: sub.uid).map {
                        FileManager.default.fileExists(atPath: $0.path)
                    } ?? false
                    rooms.append(LiveRoom(
                        uid: s.uid,
                        roomId: s.roomId,
                        uname: s.uname,
                        face: s.face,
                        title: s.title,
                        liveStatus: s.liveStatus,
                        coverURL: s.coverFromUser,
                        coverPath: hasExisting ? relPath : nil,
                        liveStartTime: s.liveTime
                    ))
                    if s.liveStatus == 1 {
                        newCovers.append((s.uid, s.coverFromUser))
                    }
                } else {
                    rooms.append(LiveRoom(
                        uid: sub.uid, roomId: sub.roomID, uname: sub.uname,
                        face: sub.face, title: "",
                        liveStatus: 0, coverURL: nil, coverPath: nil,
                        liveStartTime: 0
                    ))
                }
            }

            // 并行下载当前正在直播的封面
            await withTaskGroup(of: Void.self) { group in
                for (uid, url) in newCovers {
                    group.addTask {
                        _ = await CoverCache.download(uid: uid, remote: url)
                    }
                }
            }
            // 再扫一遍 rooms，把刚下好的封面路径补上
            rooms = rooms.map { r in
                guard r.liveStatus == 1 else { return r }
                let absURL = CoverCache.absoluteURL(forUID: r.uid)
                let exists = absURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                return LiveRoom(
                    uid: r.uid, roomId: r.roomId, uname: r.uname, face: r.face,
                    title: r.title, liveStatus: r.liveStatus, coverURL: r.coverURL,
                    coverPath: exists ? CoverCache.relativePath(forUID: r.uid) : nil,
                    liveStartTime: r.liveStartTime
                )
            }

            // 清理被移除订阅的旧封面
            CoverCache.prune(keepUIDs: Set(store.items.map(\.uid)))

            let snap = LiveSnapshot(generatedAt: Date(), rooms: rooms, errorMessage: nil)
            writeSnapshot(snap)
            lastError = nil
            resetBackoff()
        } catch {
            lastError = error.localizedDescription
            if let biliErr = error as? BiliClient.BiliError, biliErr.shouldBackoff {
                stepBackoff()
            }
            // 错误不覆盖 rooms，但标记 errorMessage 供 UI 展示
            let snap = LiveSnapshot(
                generatedAt: Date(),
                rooms: lastSnapshot.rooms,
                errorMessage: error.localizedDescription
            )
            writeSnapshot(snap)
        }
    }

    // MARK: - 退避

    private func resetBackoff() {
        currentInterval = baseInterval
    }

    private func stepBackoff() {
        currentInterval = min(currentInterval * 2, maxInterval)
    }

    // MARK: - 写快照 + 刷新 Widget

    private func writeSnapshot(_ snap: LiveSnapshot) {
        let prev = lastSnapshot
        SnapshotStore.save(snap)
        lastSnapshot = snap
        WidgetCenter.shared.reloadAllTimelines()
        Notifier.diffAndNotify(previous: prev, current: snap)
    }
}
