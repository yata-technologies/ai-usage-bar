import Foundation

/// Codex CLI が残すローカルのセッション記録からプランの上限を読む。
enum CodexProvider {
    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["CODEX_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: h)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    static func fetch() async -> ProviderUsage {
        var u = ProviderUsage(id: "codex", name: "OpenAI", short: "O")
        guard let snapshot = fromSessions() else {
            u.error = L("Codex のセッション記録に上限の情報がありません",
                        "No limit information in Codex session logs")
            return u
        }
        u.plan = snapshot.plan
        u.windows = snapshot.windows
        u.fetchedAt = snapshot.at
        u.source = L("Codex のセッション記録", "Codex session logs")
        return u
    }

    /// 最近更新されたセッションから、最も新しい使用量の記録を返す。
    static func fromSessions() -> (windows: [UsageWindow], plan: String?, at: Date)? {
        let root = home.appendingPathComponent("sessions")
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        var files: [(URL, Date)] = []
        for case let f as URL in e where f.pathExtension == "jsonl" {
            let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            files.append((f, d ?? .distantPast))
        }
        var latest: (windows: [UsageWindow], plan: String?, at: Date)?
        for (f, mtime) in files.sorted(by: { $0.1 > $1.1 }).prefix(20) {
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      obj["type"] as? String == "event_msg",
                      let payload = obj["payload"] as? [String: Any],
                      payload["type"] as? String == "token_count",
                      let rl = payload["rate_limits"] as? [String: Any],
                      (rl["limit_id"] as? String ?? "codex") == "codex" else { continue }
                let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
                    guard let w = rl[key] as? [String: Any], let pct = num(w["used_percent"]),
                          (0...100).contains(pct) else { return nil }
                    let mins = num(w["window_minutes"]).flatMap { (0...525_600).contains($0) ? $0 : nil } ?? 0
                    let reset = num(w["resets_at"]).flatMap {
                        $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil
                    }
                    return UsageWindow(label: windowLabel(seconds: mins * 60), percent: pct, resetsAt: reset, duration: mins * 60)
                }
                guard !windows.isEmpty else { continue }
                let at = parseISODate(obj["timestamp"] as? String) ?? mtime
                if latest.map({ at > $0.at }) ?? true {
                    latest = (windows, rl["plan_type"] as? String, at)
                }
                break
            }
        }
        return latest
    }
}
