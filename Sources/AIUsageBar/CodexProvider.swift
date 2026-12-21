import Foundation

/// OpenAI（ChatGPT プランの Codex 上限）。
///
/// まず Codex CLI のログイン（`~/.codex/auth.json`）で ChatGPT の使用率 API を読む。
/// 読めなければ Codex のセッション記録（`~/.codex/sessions/**.jsonl`）に残る最後の rate_limits を使う。
/// トークンの更新はしない（Codex CLI 側のトークンが入れ替わるため）。
enum CodexProvider {
    static let endpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["CODEX_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: h)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    static func fetch() async -> ProviderUsage {
        var u = ProviderUsage(id: "codex", name: "OpenAI", short: "O")
        do {
            let json = try await fetchAPI()
            u.plan = json["plan_type"] as? String
            u.windows = parseAPI(json)
            u.source = "chatgpt.com"
            return u
        } catch {
            if let s = fromSessions() {
                s.plan.map { u.plan = $0 }
                u.windows = s.windows
                u.fetchedAt = s.at
                u.source = L("Codex のセッション記録", "Codex session logs")
            } else {
                u.error = error.localizedDescription
            }
        }
        return u
    }

    static func fetchAPI() async throws -> [String: Any] {
        let url = home.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: url),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageError.message(L("Codex にログインしていません（\(url.path) がありません）",
                                   "Not logged in to Codex (\(url.path) not found)"))
        }
        guard let tokens = auth["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String else {
            throw UsageError.message(L("Codex が API キーでログインしています（プランの上限はありません）",
                                   "Codex is logged in with an API key (no plan limits)"))
        }
        var headers = ["Authorization": "Bearer \(token)", "User-Agent": "ai-usage-bar"]
        if let acct = tokens["account_id"] as? String { headers["ChatGPT-Account-Id"] = acct }
        return try await getJSON(endpoint, headers: headers)
    }

    static func parseAPI(_ json: [String: Any]) -> [UsageWindow] {
        guard let rl = json["rate_limit"] as? [String: Any] else { return [] }
        return ["primary_window", "secondary_window"].compactMap { key in
            guard let w = rl[key] as? [String: Any], let pct = num(w["used_percent"]) else { return nil }
            let secs = num(w["limit_window_seconds"]) ?? 0
            let reset = num(w["reset_at"]).map { Date(timeIntervalSince1970: $0) }
            return UsageWindow(label: windowLabel(seconds: secs), percent: pct, resetsAt: reset, duration: secs)
        }
    }

    /// 新しい順にセッション記録を見て、最後の rate_limits を返す。
    static func fromSessions() -> (windows: [UsageWindow], plan: String?, at: Date)? {
        let root = home.appendingPathComponent("sessions")
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        var files: [(URL, Date)] = []
        for case let f as URL in e where f.pathExtension == "jsonl" {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            files.append((f, d ?? .distantPast))
        }
        for (f, mtime) in files.sorted(by: { $0.1 > $1.1 }).prefix(20) {
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let rl = findRateLimits(obj) else { continue }
                let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
                    guard let w = rl[key] as? [String: Any], let pct = num(w["used_percent"]) else { return nil }
                    let mins = num(w["window_minutes"]) ?? 0
                    let reset = num(w["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                    return UsageWindow(label: windowLabel(seconds: mins * 60), percent: pct, resetsAt: reset, duration: mins * 60)
                }
                if !windows.isEmpty { return (windows, rl["plan_type"] as? String, mtime) }
            }
        }
        return nil
    }

    static func findRateLimits(_ v: Any) -> [String: Any]? {
        if let d = v as? [String: Any] {
            if let rl = d["rate_limits"] as? [String: Any] { return rl }
            for x in d.values { if let r = findRateLimits(x) { return r } }
        } else if let a = v as? [Any] {
            for x in a { if let r = findRateLimits(x) { return r } }
        }
        return nil
    }
}
