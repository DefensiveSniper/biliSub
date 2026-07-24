import SwiftUI

/// 订阅管理窗口：粘贴 URL/房间号 → 验证 → 添加；列表可删除、拖拽排序
struct SettingsView: View {
    @EnvironmentObject var store: SubscriptionStore
    @EnvironmentObject var poller: LivePoller
    @ObservedObject private var browser = BrowserPreference.shared
    @ObservedObject private var pushPlus = PushPlusClient.shared
    @ObservedObject private var loginItem = LoginItem.shared

    @State private var input: String = ""
    @State private var isAdding = false
    @State private var errorMessage: String?
    @State private var selection: Set<Int> = []
    @State private var pushTestStatus: String?
    @State private var isPushing = false
    @State private var renewStarted = false
    @State private var renewStatus: String?

    private let client = BiliClient()

    var body: some View {
        ScrollView {
            settingsContent
        }
        .frame(minWidth: 560, minHeight: 480)
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("直播订阅").font(.title2).bold()

            HStack {
                TextField("粘贴 https://live.bilibili.com/12345 或房间号", text: $input, onCommit: submit)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isAdding)
                Button(isAdding ? "添加中…" : "添加", action: submit)
                    .disabled(isAdding || input.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let err = errorMessage {
                Text(err).font(.caption).foregroundStyle(.orange)
            }

            Divider()

            HStack {
                Text("已订阅 \(store.items.count)")
                    .font(.headline)
                Spacer()
                Button("删除所选", role: .destructive) {
                    for rid in selection { store.remove(roomID: rid) }
                    selection.removeAll()
                }
                .disabled(selection.isEmpty)
            }

            List(selection: $selection) {
                ForEach(store.items) { sub in
                    HStack(spacing: 10) {
                        Image("BilibiliLogo")
                            .resizable()
                            .renderingMode(.template)
                            .foregroundStyle(Color(red: 0xFB/255.0, green: 0x72/255.0, blue: 0x99/255.0))
                            .frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sub.uname).font(.body)
                            Text("room \(sub.roomID) · uid \(sub.uid)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("打开") {
                            if let url = URL(string: sub.liveURLString) {
                                browser.open(url)
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    .tag(sub.roomID)
                }
                .onMove { source, dest in store.move(from: source, to: dest) }
            }
            .listStyle(.inset)
            // ScrollView 内嵌套 List 需要确定高度，避免布局歧义；列表自身可滚动
            .frame(height: 240)

            Divider()
            browserPicker

            Divider()
            launchSection

            Divider()
            pushPlusSection

            Divider()
            signingSection

            HStack {
                Spacer()
                Text("列表存储：~/Library/Application Support/biliSub/subscriptions.json")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 开机自启动

    private var launchSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("开机自启动").font(.headline)
                Spacer()
                Toggle("登录时启动", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            if loginItem.requiresApproval {
                Text("已被系统阻止：请到「系统设置 → 通用 → 登录项与扩展」里允许 biliSub")
                    .font(.caption).foregroundStyle(.orange)
            } else if let err = loginItem.lastError {
                Text("⚠ \(err)").font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
            Text("App 未运行时不会轮询：Widget 停在过期状态，也不会有开播通知。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    // MARK: - 签名续签

    private var signingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("签名续签").font(.headline)
                Spacer()
                if let days = ProfileExpiry.daysRemaining() {
                    Label("剩余 \(days) 天", systemImage: days <= 2 ? "exclamationmark.triangle.fill" : "key.fill")
                        .font(.caption)
                        .foregroundStyle(days <= 2 ? .orange : .secondary)
                } else {
                    Text("无法读取签名信息").font(.caption).foregroundStyle(.orange)
                }
            }
            HStack(spacing: 8) {
                Button(renewStarted ? "续签中…" : "立即续签") { startRenew() }
                    .disabled(renewStarted)
                if renewStarted { ProgressView().controlSize(.small) }
                Spacer()
                if let expire = ProfileExpiry.expirationDate() {
                    Text("到期：\(expire.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let s = renewStatus {
                Text(s).font(.caption).foregroundStyle(s.hasPrefix("⏳") ? Color.secondary : Color.orange)
            }
            Text("App 运行期间签名满 1 天会自动重建续签；此按钮用于手动触发。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func startRenew() {
        if AutoRenewalScheduler.renewNow() {
            renewStarted = true
            renewStatus = "⏳ 已在后台开始构建续签（约 1–2 分钟），成功后 App 会自动重启"
        } else {
            renewStatus = "✗ 找不到 build.sh（路径配置失效），请在仓库目录手动运行 ./build.sh --auto"
        }
    }

    // MARK: - PushPlus 微信推送

    private var pushPlusSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PushPlus 微信推送").font(.headline)
                Spacer()
                Toggle("启用", isOn: $pushPlus.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            HStack {
                Text("Token").font(.caption).frame(width: 50, alignment: .leading)
                SecureField("在 pushplus.plus 获取的 32 位 token", text: $pushPlus.token)
                    .textFieldStyle(.roundedBorder)
                    .disabled(!pushPlus.enabled)
            }
            HStack(spacing: 16) {
                Toggle("开播推送", isOn: $pushPlus.notifyOnStart)
                    .controlSize(.small)
                    .disabled(!pushPlus.enabled)
                Toggle("下播推送", isOn: $pushPlus.notifyOnStop)
                    .controlSize(.small)
                    .disabled(!pushPlus.enabled)
                Spacer()
            }
            HStack(spacing: 8) {
                Button("测试推送") { runTest() }
                    .disabled(!pushPlus.enabled || isPushing || pushPlus.token.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("立即推送当前状态") { pushCurrentStatus() }
                    .disabled(!pushPlus.enabled || isPushing || pushPlus.token.trimmingCharacters(in: .whitespaces).isEmpty)
                if isPushing { ProgressView().controlSize(.small) }
                Spacer()
                if let sent = pushPlus.lastSentAt {
                    Text("最近推送：\(sent.formatted(date: .omitted, time: .standard))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let s = pushTestStatus {
                Text(s).font(.caption).foregroundStyle(s.hasPrefix("✓") ? .green : .orange)
            } else if let err = pushPlus.lastError {
                Text("⚠ \(err)").font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
        }
    }

    private func runTest() {
        isPushing = true
        pushTestStatus = nil
        Task {
            let ok = await pushPlus.send(
                title: "biliSub 测试推送",
                content: "<p>如果你收到这条消息，说明 PushPlus 与 biliSub 的连接已就绪 ✅</p>"
            )
            isPushing = false
            pushTestStatus = ok ? "✓ 已发送，去微信「pushplus」公众号查看" : "✗ 发送失败"
        }
    }

    private func pushCurrentStatus() {
        isPushing = true
        pushTestStatus = nil
        Task {
            let ok = await pushPlus.sendStatusSummary(
                snapshot: poller.lastSnapshot,
                subscriptionCount: store.items.count
            )
            isPushing = false
            pushTestStatus = ok ? "✓ 当前状态已推送到微信" : "✗ 推送失败"
        }
    }

    // MARK: - 浏览器选择

    private var browserPicker: some View {
        HStack(spacing: 8) {
            Text("打开链接使用").font(.callout)
            Picker("", selection: Binding(
                get: { browser.selectedBundleID ?? "" },
                set: { browser.setSelection($0.isEmpty ? nil : $0) }
            )) {
                Text("系统默认").tag("")
                if !browser.available.isEmpty {
                    Divider()
                    ForEach(browser.available) { b in
                        Text(b.name).tag(b.bundleID)
                    }
                }
            }
            .labelsHidden()
            .frame(maxWidth: 240)
            Button {
                browser.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("重新扫描已安装浏览器")
            Spacer()
        }
    }

    // MARK: - 提交新订阅

    private func submit() {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard let rid = BiliClient.parseRoomID(from: raw) else {
            errorMessage = "无法从输入中解析出 room_id"
            return
        }
        if store.contains(roomID: rid) {
            errorMessage = "房间 \(rid) 已订阅"
            return
        }

        errorMessage = nil
        isAdding = true

        Task {
            defer { isAdding = false }
            do {
                let info = try await client.fetchRoomBaseInfo(roomID: rid)
                let sub = Subscription(
                    roomID: info.roomId,
                    uid: info.uid,
                    uname: info.uname,
                    face: nil,
                    addedAt: Date()
                )
                store.add(sub)
                input = ""
                poller.poke()
            } catch {
                errorMessage = "添加失败：\(error.localizedDescription)"
            }
        }
    }
}
