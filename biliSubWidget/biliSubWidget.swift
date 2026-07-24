import WidgetKit
import SwiftUI
import AppKit

// MARK: - Timeline

struct BiliSubEntry: TimelineEntry {
    let date: Date
    let snapshot: LiveSnapshot
}

struct BiliSubProvider: TimelineProvider {
    func placeholder(in context: Context) -> BiliSubEntry {
        BiliSubEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (BiliSubEntry) -> Void) {
        let snap = context.isPreview ? LiveSnapshot.placeholder : SnapshotStore.load()
        completion(BiliSubEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BiliSubEntry>) -> Void) {
        let entry = BiliSubEntry(date: Date(), snapshot: SnapshotStore.load())
        // 真正的刷新走主 App 的 reloadAllTimelines()；此处兜底 120s
        let refresh = Date().addingTimeInterval(120)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

// MARK: - Widget

struct BiliSubWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: BiliSubShared.widgetKind, provider: BiliSubProvider()) { entry in
            BiliSubWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("B 站直播订阅")
        .description("实时显示订阅的 B 站直播间开播状态。点击跳转直播间。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BiliSubWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BiliSubEntry

    var body: some View {
        switch family {
        case .systemSmall:  SmallView(snap: entry.snapshot)
        case .systemMedium: MediumView(snap: entry.snapshot)
        case .systemLarge:  LargeView(snap: entry.snapshot)
        default:            MediumView(snap: entry.snapshot)
        }
    }
}

// MARK: - Small

private struct SmallView: View {
    let snap: LiveSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(snap.liveCount > 0 ? Color.red : Color.gray)
                    .frame(width: 8, height: 8)
                Text("直播订阅").font(.system(size: 12, weight: .bold))
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(snap.liveCount)")
                    .font(.system(size: 44, weight: .heavy, design: .rounded))
                    .foregroundStyle(snap.liveCount > 0 ? .red : .secondary)
                Text("/\(snap.rooms.count)")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Text(snap.liveCount > 0 ? "在播" : "均未开播")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let first = snap.liveRooms.first {
                HStack(spacing: 4) {
                    AvatarThumb(uid: first.uid, size: 14)
                    Text(first.uname)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                }
            }
            Text(snap.generatedAt.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            SignatureCountdown(fontSize: 9)
        }
        .padding(12)
        // systemSmall 不支持 Link，整块用 widgetURL；有在播优先跳首个直播间，否则仅唤起主 App
        .widgetURL(snap.liveRooms.first.map { routedURL($0.liveURLString) })
    }
}

// MARK: - Medium

private struct MediumView: View {
    let snap: LiveSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(snap.liveCount > 0 ? Color.red : Color.gray)
                    .frame(width: 8, height: 8)
                Text("直播订阅 · \(snap.liveCount)/\(snap.rooms.count)")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(snap.generatedAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    SignatureCountdown(fontSize: 9)
                }
            }

            if let err = snap.errorMessage {
                Text(err).font(.caption).foregroundStyle(.orange).lineLimit(2)
            }

            let rows = rowsToShow(snap: snap, limit: 3)
            if rows.isEmpty {
                Spacer()
                Text(snap.rooms.isEmpty ? "尚未添加订阅" : "订阅均未开播")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(rows) { r in
                    Link(destination: routedURL(r.liveURLString)) {
                        LiveRowView(room: r, showDuration: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
    }
}

// MARK: - Large

private struct LargeView: View {
    let snap: LiveSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(snap.liveCount > 0 ? Color.red : Color.gray)
                    .frame(width: 10, height: 10)
                Text("B 站直播订阅")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Text("在播 \(snap.liveCount) / \(snap.rooms.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            if let err = snap.errorMessage {
                Text(err).font(.caption).foregroundStyle(.orange).lineLimit(2)
            }

            let rows = rowsToShow(snap: snap, limit: 6)
            if rows.isEmpty {
                Spacer()
                Text(snap.rooms.isEmpty ? "尚未添加订阅" : "订阅均未开播")
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(rows) { r in
                    Link(destination: routedURL(r.liveURLString)) {
                        LiveRowView(room: r, showDuration: true, coverVisible: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("更新于 \(snap.generatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                SignatureCountdown(fontSize: 9)
            }
        }
        .padding(14)
    }
}

// MARK: - 共用单行

private struct LiveRowView: View {
    let room: LiveRoom
    var showDuration: Bool = false
    var coverVisible: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            if coverVisible, let cover = loadCover(uid: room.uid) {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(16.0/9.0, contentMode: .fill)
                    .frame(width: 48, height: 27)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            AvatarThumb(uid: room.uid, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(room.uname)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(room.title.isEmpty ? "— 未开播 —" : room.title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if room.isLive {
                HStack(spacing: 3) {
                    Circle().fill(Color.red).frame(width: 5, height: 5)
                    Text(showDuration ? formatDuration(start: room.liveStartTime) : "LIVE")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                }
                .foregroundStyle(.red)
            }
        }
    }
}

/// B 站品牌色（#FB7299）
private let bilibiliPink = Color(red: 0xFB/255.0, green: 0x72/255.0, blue: 0x99/255.0)

/// 签名剩余天数。读取本 appex 自己的 embedded.provisionprofile——
/// 与主 App 同一次构建签发，到期时间只差秒级，可代表整个安装包
private struct SignatureCountdown: View {
    var fontSize: CGFloat = 9
    var body: some View {
        if let days = ProfileExpiry.daysRemaining() {
            HStack(spacing: 3) {
                Image(systemName: days <= 2 ? "exclamationmark.triangle.fill" : "key.fill")
                    .font(.system(size: fontSize - 1))
                Text("签名 \(days)d")
                    .font(.system(size: fontSize, weight: .medium))
            }
            .foregroundStyle(days <= 2 ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
        }
    }
}

private struct AvatarThumb: View {
    let uid: Int64
    var size: CGFloat = 16
    var body: some View {
        // Widget 不下载每个 UP 主的头像（文件多 + 刷新预算受限）
        // 统一用 Bilibili 官方 logo 作占位，粉色为品牌色
        Image("BilibiliLogo")
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(bilibiliPink)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}

// MARK: - 帮手

/// 把直播 URL 包成 bilisub://open?u=<encoded>，由主 App 路由到用户选定的浏览器。
/// 主 App 未运行时，LaunchServices 会先启动主 App 再投递 URL。
private func routedURL(_ raw: String) -> URL {
    let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? raw
    return URL(string: "bilisub://open?u=\(encoded)") ?? URL(string: raw)!
}

private func rowsToShow(snap: LiveSnapshot, limit: Int) -> [LiveRoom] {
    // 优先直播中，其次按订阅顺序
    let live = snap.liveRooms
    if live.count >= limit { return Array(live.prefix(limit)) }
    let offline = snap.rooms.filter { !$0.isLive }
    return Array((live + offline).prefix(limit))
}

private func loadCover(uid: Int64) -> NSImage? {
    guard let url = BiliSubShared.coverDirURL?.appendingPathComponent("\(uid).jpg"),
          FileManager.default.fileExists(atPath: url.path)
    else { return nil }
    return NSImage(contentsOf: url)
}

private func formatDuration(start: Int64) -> String {
    guard start > 0 else { return "LIVE" }
    let elapsed = max(0, Int(Date().timeIntervalSince1970) - Int(start))
    let h = elapsed / 3600
    let m = (elapsed % 3600) / 60
    if h > 0 { return String(format: "%d:%02d", h, m) }
    return String(format: "%02d:%02d", m, elapsed % 60)
}
