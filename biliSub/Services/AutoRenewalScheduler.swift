import Darwin
import Foundation

/// 「使用时续签」：App 运行期间周期性自查 embedded.provisionprofile 的剩余有效期，
/// 签名签发满 1 天（剩余 < 6 天）就后台触发 `build.sh --auto` 重建续签。
/// 不安装任何 launchd 定时任务；App 没在运行（服务未被使用）时不做任何事。
/// 脚本先构建、成功后才替换并重启本 App，因此构建失败不影响当前进程，下个周期自动重试。
enum AutoRenewalScheduler {
    /// 旧方案安装的 launchd 定时任务，启动时发现即卸载
    private static let legacyLabel = "com.bilisub.autobuild"
    /// 7 天 profile 剩余不足 6 天（≈ 签发满 1 天）就续签 → 使用期间每天续一次
    private static let renewThreshold: TimeInterval = 6 * 86400
    /// 运行期间的自查周期
    private static let checkInterval: TimeInterval = 6 * 3600
    /// 两次触发之间的最短间隔，防止异常情况下高频重复拉起构建
    private static let attemptCooldown: TimeInterval = 2 * 3600
    private static let lastAttemptKey = "AutoRenewal.lastAttemptAt"

    static func start() {
        Task.detached(priority: .background) {
            removeLegacyLaunchAgent()
            // 等 App 启动稳定后再做首次检查
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
            while true {
                checkAndRenewIfDue()
                try? await Task.sleep(nanoseconds: UInt64(checkInterval * 1_000_000_000))
            }
        }
    }

    /// 手动触发续签（设置界面按钮）。跳过阈值与冷却检查；build.sh 自带并发锁防重入。
    /// 返回 false 表示找不到 build.sh。
    @discardableResult
    static func renewNow() -> Bool {
        guard let script = configuredScriptPath(),
              FileManager.default.fileExists(atPath: script)
        else {
            NSLog("biliSub AutoRenewal: 手动续签失败——找不到 build.sh")
            return false
        }
        UserDefaults.standard.set(Date(), forKey: lastAttemptKey)
        NSLog("biliSub AutoRenewal: 手动触发续签")
        spawnRenewal(script: script)
        return true
    }

    private static func checkAndRenewIfDue() {
        guard let expire = ProfileExpiry.expirationDate() else {
            NSLog("biliSub AutoRenewal: 读取不到 profile 到期时间，跳过本次检查")
            return
        }
        let remaining = expire.timeIntervalSinceNow
        guard remaining < renewThreshold else { return }

        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: lastAttemptKey) as? Date,
           Date().timeIntervalSince(last) < attemptCooldown {
            return
        }

        guard let script = configuredScriptPath(),
              FileManager.default.fileExists(atPath: script)
        else {
            NSLog("biliSub AutoRenewal: 找不到 build.sh（Info.plist 未配置或路径失效），无法续签")
            return
        }

        defaults.set(Date(), forKey: lastAttemptKey)
        NSLog("biliSub AutoRenewal: 签名剩余 %.1f 天，触发重建续签", remaining / 86400)
        spawnRenewal(script: script)
    }

    /// 后台运行 build.sh --auto，输出并入 autobuild.log。
    /// 不等待结束：重建成功时脚本会 killall 本 App 并重新拉起，孤儿进程不受父进程退出影响。
    private static func spawnRenewal(script: String) {
        let logDir = ("~/Library/Logs/biliSub" as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        // $0 = 脚本路径，$1 = 日志路径，避免路径拼进命令串
        process.arguments = ["-c", #"exec "$0" --auto >> "$1" 2>&1"#, script, logDir + "/autobuild.log"]
        do {
            try process.run()
        } catch {
            NSLog("biliSub AutoRenewal: 启动 build.sh 失败: \(error.localizedDescription)")
        }
    }

    /// 读取构建阶段写入 Info.plist 的 build.sh 路径。
    private static func configuredScriptPath() -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "BiliSubAutobuildScriptPath") as? String,
              !raw.isEmpty
        else { return nil }
        return (raw as NSString).expandingTildeInPath
    }

    /// 卸载旧方案遗留的 launchd 定时任务。
    private static func removeLegacyLaunchAgent() {
        let plistPath = ("~/Library/LaunchAgents/\(legacyLabel).plist" as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: plistPath) else { return }

        let bootout = Process()
        bootout.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        bootout.arguments = ["bootout", "gui/\(getuid())/\(legacyLabel)"]
        bootout.standardOutput = Pipe()
        bootout.standardError = Pipe()
        try? bootout.run()
        bootout.waitUntilExit()

        try? FileManager.default.removeItem(atPath: plistPath)
        NSLog("biliSub AutoRenewal: 已卸载旧的 launchd 定时续签任务")
    }
}
