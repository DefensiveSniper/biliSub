import Foundation

/// 极简 .env 解析器。
///
/// 加载顺序：
/// 1. `~/Library/Application Support/biliSub/.env`（由 `build.sh` 在安装时从仓库根同步过来；
///    主 App 禁用沙盒，可直接读）
/// 2. 仓库根的 `.env`（开发期 fallback：例如直接从 Xcode 跑 Debug 配置时，
///    用 `BILISUB_REPO` 环境变量指向 repo 路径即可命中）
/// 3. `Bundle.main` 内的 `.env`（如果将来选择把它打包进 .app/Contents/Resources）
///
/// 解析规则：忽略空行与 `#` 注释，支持 `KEY=VALUE` 与 `KEY="VALUE"`/`KEY='VALUE'`，
/// `=` 之后的内容（除两端引号外）作为整体保留。
enum Env {
    private static let parsed: [String: String] = loadAndParse()

    /// 取一个键。不存在或空字符串都返回 nil。
    static func string(_ key: String) -> String? {
        guard let v = parsed[key], !v.isEmpty else { return nil }
        return v
    }

    // MARK: - 加载

    private static func loadAndParse() -> [String: String] {
        guard let url = locate(), let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        return parse(raw)
    }

    private static func locate() -> URL? {
        let fm = FileManager.default

        // 1. 用户目录（build.sh 同步目标）
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let userEnv = support
                .appendingPathComponent("biliSub", isDirectory: true)
                .appendingPathComponent(".env", isDirectory: false)
            if fm.fileExists(atPath: userEnv.path) { return userEnv }
        }

        // 2. 开发期：通过环境变量指向 repo 根（Xcode Debug 跑时方便）
        if let repo = ProcessInfo.processInfo.environment["BILISUB_REPO"] {
            let dev = URL(fileURLWithPath: repo).appendingPathComponent(".env")
            if fm.fileExists(atPath: dev.path) { return dev }
        }

        // 3. App bundle 内（如以后选择打包进 Resources）
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent(".env")
            if fm.fileExists(atPath: bundled.path) { return bundled }
        }

        return nil
    }

    // MARK: - 解析

    private static func parse(_ content: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in content.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2 {
                if (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
                   (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                }
            }
            if !key.isEmpty { result[key] = String(value) }
        }
        return result
    }
}
