import CryptoKit
import Foundation

/// Claude のプラン上限を、Claude Code が手元に残す2種類の記録から読む。
///
/// - 公式ステータスラインから `--record-claude-usage` で保存したもの。対話画面でしか更新されない。
/// - Claude Code が `.claude.json` に残す使用量のキャッシュ。T3 Code など画面なしの利用でも更新される。
///
/// プロファイル（`CLAUDE_CONFIG_DIR`）ごとに、新しいほうを使う。
enum ClaudeProvider {
    private struct Limits: Codable {
        let fiveHour: Window?
        let sevenDay: Window?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
        }

        var windows: [UsageWindow] {
            [fiveHour?.usage(duration: 18_000), sevenDay?.usage(duration: 604_800)].compactMap { $0 }
        }
    }

    private struct Window: Codable {
        let usedPercentage: Double?
        let resetsAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercentage = "used_percentage"
            case resetsAt = "resets_at"
        }

        func usage(duration: TimeInterval) -> UsageWindow? {
            guard let usedPercentage, (0...100).contains(usedPercentage),
                  let resetsAt, resetsAt.isFinite, resetsAt > 0 else { return nil }
            return UsageWindow(label: windowLabel(seconds: duration), percent: usedPercentage,
                               resetsAt: Date(timeIntervalSince1970: resetsAt), duration: duration)
        }
    }

    private struct StatusLineInput: Decodable {
        let rateLimits: Limits?

        enum CodingKeys: String, CodingKey {
            case rateLimits = "rate_limits"
        }
    }

    private struct Snapshot: Codable {
        let profile: String?
        let capturedAt: Date
        let limits: Limits
    }

    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AIUsageBar/ClaudeUsage", isDirectory: true)
    }

    private static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    private static var configuredDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    /// 設定ディレクトリから、プロファイルの識別子と表示名を決める。既定のプロファイルに表示名は無い。
    private static func identity(of config: URL) -> (key: String, profile: String?) {
        let canonical = config.standardizedFileURL.resolvingSymlinksInPath()
        if canonical.path == defaultDirectory.standardizedFileURL.resolvingSymlinksInPath().path {
            return ("default", nil)
        }
        let key = SHA256.hash(data: Data(canonical.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return (key, canonical.lastPathComponent)
    }

    /// Claude Code が公式ステータスラインに渡す JSON から、上限枠だけを保存する。
    static func recordUsage() throws {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let limits = try JSONDecoder().decode(StatusLineInput.self, from: input).rateLimits,
              !limits.windows.isEmpty else { return }

        let (key, profile) = identity(of: configuredDirectory ?? defaultDirectory)
        let snapshot = Snapshot(profile: profile, capturedAt: Date(), limits: limits)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(key).appendingPathExtension("json")
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    static func fetchAll() async -> [ProviderUsage] {
        var latest: [String: ProviderUsage] = [:]
        for (key, usage) in statusLineUsages() + cachedUsages()
        where latest[key].map({ usage.fetchedAt > $0.fetchedAt }) ?? true {
            latest[key] = usage
        }
        // 既定のプロファイルを先頭に、残りは名前順に並べる。
        let usages = latest.values.sorted { ($0.profile ?? "", $0.id) < ($1.profile ?? "", $1.id) }
        if !usages.isEmpty { return usages }

        var usage = ProviderUsage(id: "claude", name: "Claude", short: "C")
        usage.error = L("Claude Code の使用量の記録がまだありません", "No Claude Code usage recorded yet")
        return [usage]
    }

    private static func usage(key: String, profile: String?, windows: [UsageWindow],
                              at date: Date, source: String) -> ProviderUsage {
        var usage = ProviderUsage(id: key == "default" ? "claude" : "claude:\(key)", name: "Claude", short: "C")
        usage.profile = profile
        usage.windows = windows
        usage.fetchedAt = date
        usage.source = source
        return usage
    }

    // MARK: - ステータスラインの記録

    private static func statusLineUsages() -> [(String, ProviderUsage)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                     includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
            let windows = snapshot.limits.windows
            guard !windows.isEmpty else { return nil }
            let key = file.deletingPathExtension().lastPathComponent
            return (key, usage(key: key, profile: snapshot.profile, windows: windows, at: snapshot.capturedAt,
                               source: L("Claude Code のステータスライン", "Claude Code status line")))
        }
    }

    // MARK: - .claude.json のキャッシュ

    /// `.claude.json` の `cachedUsageUtilization` を読む。公開された形式ではないので、読めないものは飛ばす。
    /// 同じファイルにあるアカウント情報などは使わない。
    private static func cachedUsages() -> [(String, ProviderUsage)] {
        cacheFiles().compactMap { file, config in
            guard let data = try? Data(contentsOf: file),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cache = root["cachedUsageUtilization"] as? [String: Any],
                  let fetchedAt = num(cache["fetchedAtMs"]), fetchedAt.isFinite, fetchedAt > 0,
                  let utilization = cache["utilization"] as? [String: Any] else { return nil }
            let windows = parse(utilization)
            guard !windows.isEmpty else { return nil }
            let (key, profile) = identity(of: config)
            return (key, usage(key: key, profile: profile, windows: windows,
                               at: Date(timeIntervalSince1970: fetchedAt / 1000),
                               source: L("Claude Code の使用量キャッシュ", "Claude Code usage cache")))
        }
    }

    /// 読む対象の `.claude.json` と、それが属する設定ディレクトリ。
    /// 既定のプロファイルはホーム直下、`CLAUDE_CONFIG_DIR` を分けたものはその中に置かれる。
    /// 常駐アプリには `CLAUDE_CONFIG_DIR` が渡らないので、ホーム直下の `.claude*` を探す。
    private static func cacheFiles() -> [(file: URL, config: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        var configs = names.filter { $0 == ".claude" || $0.hasPrefix(".claude-") }
            .sorted().map { home.appendingPathComponent($0) }
        if let configuredDirectory { configs.append(configuredDirectory) }
        return [(home.appendingPathComponent(".claude.json"), defaultDirectory)]
            + configs.map { ($0.appendingPathComponent(".claude.json"), $0) }
    }

    private static func parse(_ json: [String: Any]) -> [UsageWindow] {
        // 新しい形式は limits[] に全部の枠が並ぶ。無ければ five_hour / seven_day を見る。
        if let limits = json["limits"] as? [[String: Any]], !limits.isEmpty {
            return limits.compactMap { l in
                guard let pct = num(l["percent_precise"]) ?? num(l["percent"]),
                      pct.isFinite, pct >= 0 else { return nil }
                return UsageWindow(
                    label: label(for: l),
                    percent: pct,
                    resetsAt: parseISODate(l["resets_at"] as? String),
                    active: (l["is_active"] as? Bool) ?? true,
                    scoped: isScoped(l),
                    duration: duration(for: l)
                )
            }
        }
        let weekly = L("週", "Weekly")
        let legacy: [(String, String)] = [
            ("five_hour", L("5時間", "5-hour")), ("seven_day", scoped(weekly, L("全体", "all"))),
            ("seven_day_opus", scoped(weekly, "Opus")), ("seven_day_sonnet", scoped(weekly, "Sonnet")),
        ]
        return legacy.compactMap { key, label in
            guard let w = json[key] as? [String: Any], let pct = num(w["utilization"]),
                  pct.isFinite, pct >= 0 else { return nil }
            return UsageWindow(label: label, percent: pct, resetsAt: parseISODate(w["resets_at"] as? String),
                               scoped: key.hasSuffix("_opus") || key.hasSuffix("_sonnet"),
                               duration: key == "five_hour" ? 18_000 : 604_800)
        }
    }

    /// モデル（Opus など）や利用面に限った枠か。
    private static func isScoped(_ l: [String: Any]) -> Bool {
        let scope = l["scope"] as? [String: Any]
        return scope?["model"] is [String: Any] || scope?["surface"] is [String: Any]
    }

    private static func duration(for limit: [String: Any]) -> TimeInterval? {
        if let seconds = num(limit["limit_window_seconds"]), seconds > 0 { return seconds }
        switch limit["group"] as? String {
        case "weekly": return 604_800
        case "daily": return 86_400
        case "session", "five_hour": return 18_000
        case "hourly": return 3_600
        default: return nil
        }
    }

    private static func label(for l: [String: Any]) -> String {
        let kind = l["kind"] as? String ?? ""
        let group = l["group"] as? String ?? ""
        let base: String
        switch group {
        case "weekly": base = L("週", "Weekly")
        case "hourly": base = L("1時間", "Hourly")
        case "session", "five_hour": base = L("5時間", "5-hour")
        case "daily": base = L("1日", "Daily")
        default: base = group.isEmpty ? kind : group
        }
        let scope = l["scope"] as? [String: Any]
        let model = (scope?["model"] as? [String: Any])?["display_name"] as? String
        let surface = (scope?["surface"] as? [String: Any])?["display_name"] as? String
        if let s = model ?? surface { return scoped(base, s) }
        return kind.hasSuffix("_all") ? scoped(base, L("全体", "all")) : base
    }

    /// 「週（Opus）」/「Weekly (Opus)」の形にする。
    private static func scoped(_ base: String, _ scope: String) -> String {
        L("\(base)（\(scope)）", "\(base) (\(scope))")
    }
}
