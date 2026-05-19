import Foundation
import UserNotifications

/// 开播 / 下播事件 → 系统通知
enum Notifier {

    /// 请求权限：启动时调一次即可
    static func requestAuthorizationIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// 对比前后两次快照，为新开播/新下播的订阅发通知
    static func diffAndNotify(previous: LiveSnapshot, current: LiveSnapshot) {
        let prevLive = Set(previous.liveRooms.map(\.uid))
        let currLive = Set(current.liveRooms.map(\.uid))
        let startedUIDs = currLive.subtracting(prevLive)
        let stoppedUIDs = prevLive.subtracting(currLive)

        for uid in startedUIDs {
            if let r = current.rooms.first(where: { $0.uid == uid }) {
                post(title: "\(r.uname) 开播了", body: r.title.isEmpty ? "点击打开直播间" : r.title, url: r.liveURLString, id: "start-\(uid)")
                Task { await PushPlusClient.shared.notifyStart(r) }
            }
        }
        for uid in stoppedUIDs {
            if let r = previous.rooms.first(where: { $0.uid == uid }) {
                post(title: "\(r.uname) 已下播", body: "", url: nil, id: "stop-\(uid)")
                Task { await PushPlusClient.shared.notifyStop(r) }
            }
        }
    }

    private static func post(title: String, body: String, url: String?, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let url { content.userInfo = ["url": url] }
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }
}
