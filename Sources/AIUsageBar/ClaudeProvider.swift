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
                throw UsageError.message(L("ログインの期限切れ。Claude Code を一度起動してください", "Login expired. Launch Claude Code once to renew it"))
            }
            guard let token = cred["accessToken"] as? String else {
                throw UsageError.message(L("キーチェーンにトークンがありません", "No token in the keychain"))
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
    ///
    /// 同じサービス名の項目が複数あることがある（古い版が `acct=unknown` で MCP の OAuth だけを
    /// 持つ項目を残している等）。`-a` なしだと先に見つかった方が返るので、Claude Code が書く
    /// ログインユーザー名のアカウントを先に読み、`claudeAiOauth` を持つ項目を採る。
    static func readCredential() throws -> [String: Any] {
        var found = false
        for account in [NSUserName(), nil] {
            guard let data = runSecurity(account: account) else { continue }
            found = true
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let oauth = obj["claudeAiOauth"] as? [String: Any] {
                return oauth
            }
        }
        if found {
            throw UsageError.message(L("キーチェーンの内容を読めません", "Could not read the keychain item"))
        }
        throw UsageError.message(L("Claude Code のログイン情報がキーチェーンにありません", "Claude Code login not found in the keychain"))
    }

    private static func runSecurity(account: String?) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service] + (account.map { ["-a", $0] } ?? []) + ["-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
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
                    active: (l["is_active"] as? Bool) ?? true,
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
            guard let w = json[key] as? [String: Any], let pct = num(w["utilization"]) else { return nil }
            return UsageWindow(label: label, percent: pct, resetsAt: parseISODate(w["resets_at"] as? String),
                               duration: key == "five_hour" ? 18_000 : 604_800)
        }
    }

    static func duration(for limit: [String: Any]) -> TimeInterval? {
        if let seconds = num(limit["limit_window_seconds"]), seconds > 0 { return seconds }
        switch limit["group"] as? String {
        case "weekly": return 604_800
        case "daily": return 86_400
        case "session", "five_hour": return 18_000
        case "hourly": return 3_600
        default: return nil
        }
    }

    static func label(for l: [String: Any]) -> String {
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
    static func scoped(_ base: String, _ scope: String) -> String {
        L("\(base)（\(scope)）", "\(base) (\(scope))")
    }
}
