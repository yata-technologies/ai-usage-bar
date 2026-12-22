import Foundation

/// Claude のプラン上限（Claude Code のログインで見える使用率）。
///
/// トークンは Claude Code がキーチェーンに置いたもの（`Claude Code-credentials`）を読むだけで、
/// 更新（refresh）はしない。更新すると Claude Code 側のトークンが入れ替わるため。
/// 期限切れのときは Claude Code を一度起動すれば直る。
enum ClaudeProvider {
    static let service = "Claude Code-credentials"
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    /// キーチェーンにある Claude Code のログインを全部読み、アカウント（組織）ごとに使用率を取る。
    /// 個人プランと Team など、`CLAUDE_CONFIG_DIR` を分けて複数ログインしている場合に全部出すため。
    static func fetchAll() async -> [ProviderUsage] {
        let creds = readCredentials()
        if creds.isEmpty {
            var u = ProviderUsage(id: "claude", name: "Claude", short: "C", source: "api.anthropic.com")
            u.error = L("Claude Code のログイン情報がキーチェーンにありません。Claude Code で /login してください",
                        "No Claude Code login in the keychain. Run /login in Claude Code")
            return [u]
        }
        return await withTaskGroup(of: (Int, ProviderUsage).self) { group in
            for (i, c) in creds.enumerated() {
                group.addTask { (i, await fetch(id: c.id, cred: c.oauth)) }
            }
            var out: [(Int, ProviderUsage)] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    static func fetch(id: String, cred: [String: Any]) async -> ProviderUsage {
        var u = ProviderUsage(id: id, name: "Claude", short: "C", source: "api.anthropic.com")
        u.plan = cred["subscriptionType"] as? String
        do {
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
    /// Claude Code はログイン情報を `Claude Code-credentials` に置き、`CLAUDE_CONFIG_DIR` を指定すると
    /// 後ろに識別子の付いた `Claude Code-credentials-xxxxxxxx` に置く。付かないほうには MCP の情報しか
    /// 無いこともあるので、全部を見て、ログイン（claudeAiOauth）を持つものを組織ごとに1つずつ返す。
    /// 同じ人が個人と Team でログインしていると accountUuid は同じなので、organizationUuid で分ける。
    /// 同じ組織が複数あれば期限がいちばん先のものを使う。
    static func readCredentials() -> [(id: String, oauth: [String: Any])] {
        var found: [(id: String, oauth: [String: Any])] = []
        for name in credentialServices() {
            // 同じサービス名で acct=unknown（MCP の情報だけ）と acct=<ユーザー名> の2つがあることがある。
            // -a なしだと前者が返るので、Claude Code が書くログインユーザー名のほうを先に読む。
            let oauth = [["-a", NSUserName()], []].lazy.compactMap { account -> [String: Any]? in
                guard let data = run(["find-generic-password", "-s", name] + account + ["-w"]),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let oauth = obj["claudeAiOauth"] as? [String: Any],
                      oauth["accessToken"] is String else { return nil }
                return oauth
            }.first
            guard let oauth else { continue }
            let id = "claude:" + ((oauth["organizationUuid"] as? String) ?? name)
            if let i = found.firstIndex(where: { $0.id == id }) {
                if (num(oauth["expiresAt"]) ?? 0) > (num(found[i].oauth["expiresAt"]) ?? 0) { found[i].oauth = oauth }
            } else {
                found.append((id, oauth))
            }
        }
        return found
    }

    /// キーチェーンにある `Claude Code-credentials` で始まる項目の名前。
    /// dump-keychain は（-d を付けなければ）属性だけを出し、中身は読まない。
    static func credentialServices() -> [String] {
        var names = [service]
        if let data = run(["dump-keychain"]), let text = String(data: data, encoding: .utf8) {
            let prefix = "\"svce\"<blob>=\""
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix(prefix), t.hasSuffix("\"") else { continue }
                let name = String(t.dropFirst(prefix.count).dropLast())
                if name.hasPrefix(service), !names.contains(name) { names.append(name) }
            }
        }
        return names
    }

    /// `/usr/bin/security` を実行して標準出力を返す。失敗したら nil。
    static func run(_ args: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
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
            guard let w = json[key] as? [String: Any], let pct = num(w["utilization"]) else { return nil }
            return UsageWindow(label: label, percent: pct, resetsAt: parseISODate(w["resets_at"] as? String),
                               scoped: key.hasSuffix("_opus") || key.hasSuffix("_sonnet"),
                               duration: key == "five_hour" ? 18_000 : 604_800)
        }
    }

    /// モデル（Opus など）や利用面に限った枠か。
    static func isScoped(_ l: [String: Any]) -> Bool {
        let scope = l["scope"] as? [String: Any]
        return scope?["model"] is [String: Any] || scope?["surface"] is [String: Any]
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
