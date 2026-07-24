import Foundation
import ServiceManagement
import Combine

/// 开机自启动（登录项）。
///
/// 这不是锦上添花的便利项，而是可用性前提：macOS 没有 BGAppRefreshTask，轮询完全依赖主 App 常驻。
/// App 一旦不在运行，Widget 只能读到过期快照、通知也不会再推——表现上和「组件坏了」无法区分。
///
/// 用 SMAppService（macOS 13+）而非已废弃的 SMLoginItemSetEnabled：注册记录挂在 bundle ID 上、
/// 由系统的后台任务管理统一维护，用户可在「系统设置 → 通用 → 登录项与扩展」里自行关闭。
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    /// 用户意图，与系统实际注册状态分开存：系统状态可能因整包替换、用户在系统设置里关闭而漂移。
    private static let defaultsKey = "biliSub.launchAtLogin"

    @Published private(set) var isEnabled = false
    /// 用户在系统设置里手动禁用过；App 无法代为恢复，只能提示去系统设置放行
    @Published private(set) var requiresApproval = false
    @Published private(set) var lastError: String?

    private init() {
        refresh()
    }

    /// 启动时校准。首次运行默认开启；若用户想要自启但注册已失效则补注册。
    ///
    /// 补注册不是多余的：build.sh 每次续签都会 `rm -rf` 掉整个 /Applications/biliSub.app 再拷回，
    /// 注册指向的 bundle 被换过，这里每次启动重新确认一遍即可自愈。
    func syncOnLaunch() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.defaultsKey) == nil {
            defaults.set(true, forKey: Self.defaultsKey)
        }
        guard defaults.bool(forKey: Self.defaultsKey) else { return }
        refresh()
        if !isEnabled, !requiresApproval {
            setEnabled(true)
        }
        NSLog("biliSub LoginItem: 开机自启状态 = %@", Self.describe(SMAppService.mainApp.status))
    }

    private static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled:          return "已启用"
        case .requiresApproval: return "被用户在系统设置里禁用"
        case .notRegistered:    return "未注册"
        case .notFound:         return "系统找不到该 App"
        @unknown default:       return "未知(\(status.rawValue))"
        }
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.defaultsKey)
        lastError = nil
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
            NSLog("biliSub LoginItem: %@失败: %@", on ? "注册" : "注销", error.localizedDescription)
        }
        refresh()
    }

    private func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        requiresApproval = status == .requiresApproval
    }
}
