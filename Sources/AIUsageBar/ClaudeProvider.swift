import Foundation

/// Claude のプラン上限（Claude Code のログインで見える使用率）。
///
/// トークンは Claude Code がキーチェーンに置いたもの（`Claude Code-credentials`）を読むだけで、
/// 更新（refresh）はしない。更新すると Claude Code 側のトークンが入れ替わるため。
/// 期限切れのときは Claude Code を一度起動すれば直る。
enum ClaudeProvider {
    static let service = "Claude Code-credentials"
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    static func fetch() async -> ProviderUsage {
        var u = ProviderUsage(name: "Claude", short: "C", source: "api.anthropic.com")
        do {
            let cred = try readCredential()
            u.plan = cred["subscriptionType"] as? String
            if let exp = num(cred["expiresAt"]), Date(timeIntervalSince1970: exp / 1000) < Date() {
                throw UsageError.message("ログインの期限切れ。Claude Code を一度起動してください")
            }
            guard let token = cred["accessToken"] as? String else {
                throw UsageError.message("キーチェーンにトークンがありません")
            }
            let json = try await getJSON(endpoint, headers: [
                "Authorization": "Bearer \(token)",
                "anthropic-beta": "oauth-2025-04-20",
                "User-Agent": "ai-usage-bar",
            ])
            u.windows = parse(json)
        } catch {
            u.error = error.localizedDescription
        }
        return u
    }

    /// `security` コマンド経由で読む。キーチェーン項目の ACL に `security` が入っているので、
    /// アプリ自身が Security.framework で読むときのような許可ダイアログが出ない。
    static func readCredential() throws -> [String: Any] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service, "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw UsageError.message("Claude Code のログイン情報がキーチェーンにありません")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = obj["claudeAiOauth"] as? [String: Any] else {
            throw UsageError.message("キーチェーンの内容を読めません")
        }
        return oauth
    }

    static func parse(_ json: [String: Any]) -> [UsageWindow] {
        // 新しい応答は limits[] に全部の枠が並ぶ。無ければ five_hour / seven_day を見る。
        if let limits = json["limits"] as? [[String: Any]], !limits.isEmpty {
            return limits.compactMap { l in
                guard let pct = num(l["percent_precise"]) ?? num(l["percent"]) else { return nil }
                return UsageWindow(
                    label: label(for: l),
                    percent: pct,
                    resetsAt: parseISODate(l["resets_at"] as? String),
                    active: (l["is_active"] as? Bool) ?? true
                )
            }
        }
        let legacy: [(String, String)] = [
            ("five_hour", "5時間"), ("seven_day", "週（全体）"),
            ("seven_day_opus", "週（Opus）"), ("seven_day_sonnet", "週（Sonnet）"),
        ]
        return legacy.compactMap { key, label in
            guard let w = json[key] as? [String: Any], let pct = num(w["utilization"]) else { return nil }
            return UsageWindow(label: label, percent: pct, resetsAt: parseISODate(w["resets_at"] as? String))
        }
    }

    static func label(for l: [String: Any]) -> String {
        let kind = l["kind"] as? String ?? ""
        let group = l["group"] as? String ?? ""
        let base: String
        switch group {
        case "weekly": base = "週"
        case "session", "five_hour", "hourly": base = "5時間"
        case "daily": base = "1日"
        default: base = group.isEmpty ? kind : group
        }
        let scope = l["scope"] as? [String: Any]
        let model = (scope?["model"] as? [String: Any])?["display_name"] as? String
        let surface = (scope?["surface"] as? [String: Any])?["display_name"] as? String
        if let s = model ?? surface { return "\(base)（\(s)）" }
        return kind.hasSuffix("_all") ? "\(base)（全体）" : base
    }
}
