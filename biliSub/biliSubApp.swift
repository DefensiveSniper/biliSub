import SwiftUI
import AppKit
import WidgetKit

@main
struct BiliSubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(openSettings: appDelegate.showSettings)
                .environmentObject(appDelegate.store)
                .environmentObject(appDelegate.poller)
        } label: {
            Image("BilibiliLogo")
                .renderingMode(.template)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    private var settingsWindow: NSWindow?
    let store = SubscriptionStore()
    lazy var poller = LivePoller(store: store)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LoginItem.shared.syncOnLaunch()
        AutoRenewalScheduler.start()
        Notifier.requestAuthorizationIfNeeded()
        poller.start()
    }

    /// 处理来自 Widget / 外部的 bilisub://open?u=<encoded-url>。
    /// 真正的 https 链接交给用户选定的浏览器打开。
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme == "bilisub", url.host == "open",
                  let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let raw = comps.queryItems?.first(where: { $0.name == "u" })?.value,
                  let target = URL(string: raw),
                  target.scheme == "https" || target.scheme == "http"
            else { continue }
            BrowserPreference.shared.open(target)
        }
    }

    /// 打开订阅管理窗口（被菜单栏调用）
    func showSettings() {
        if settingsWindow == nil {
            let content = SettingsView()
                .environmentObject(store)
                .environmentObject(poller)
            let hosting = NSHostingController(rootView: content)
            let window = NSWindow(contentViewController: hosting)
            window.title = "biliSub 订阅管理"
            window.setContentSize(NSSize(width: 560, height: 680))
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// 菜单栏弹出面板：最小信息 + 快捷入口
struct MenuBarContentView: View {
    @EnvironmentObject var store: SubscriptionStore
    @EnvironmentObject var poller: LivePoller
    let openSettings: () -> Void

    var body: some View {
        let snap = poller.lastSnapshot
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image("BilibiliLogo")
                    .resizable()
                    .renderingMode(.template)
                    .foregroundStyle(Color(red: 0xFB/255.0, green: 0x72/255.0, blue: 0x99/255.0))
                    .frame(width: 16, height: 16)
                Text("biliSub").font(.headline)
                Spacer()
                Text("订阅 \(store.items.count) · 在播 \(snap.liveCount)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let err = poller.lastError {
                Text("⚠ \(err)").font(.caption2).foregroundStyle(.orange).lineLimit(2)
            }
            Divider()

            if store.items.isEmpty {
                Text("还没有订阅。点「设置」添加你的第一个直播间。")
                    .font(.callout).foregroundStyle(.secondary)
            } else if snap.liveRooms.isEmpty {
                Text("订阅均未开播")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(snap.liveRooms.prefix(6)) { room in
                    Button {
                        if let url = URL(string: room.liveURLString) {
                            BrowserPreference.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color.red).frame(width: 8, height: 8)
                            Text(room.uname).font(.callout).lineLimit(1)
                            Spacer()
                            Text(room.title).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
            HStack(spacing: 8) {
                Button("设置…") { openSettings() }
                Button("立即刷新") { poller.poke() }
                Spacer()
                if let days = ProfileExpiry.daysRemaining() {
                    Label("签名 \(days)d", systemImage: days <= 2 ? "exclamationmark.triangle.fill" : "key.fill")
                        .font(.caption2)
                        .foregroundStyle(days <= 2 ? .orange : .secondary)
                        .help("embedded.provisionprofile 到期倒计时。App 运行期间每天自动重建续签；若长期未运行导致签名过期，手动跑一次 ./build.sh --auto 即可恢复。")
                }
                Text(snap.generatedAt.formatted(date: .omitted, time: .standard))
                    .font(.caption2).foregroundStyle(.tertiary)
                Button("退出") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 340)
    }
}
